{{
    config(
        materialized="incremental",
        snowflake_warehouse="POLYMARKET",
        unique_key="date",
        incremental_strategy="delete+insert",
        incremental_predicates=["DBT_INTERNAL_DEST.date >= dateadd(day, -14, sysdate())"]
    )
}}

with transfers as (
    select
        trunc(block_timestamp, 'day') as date,
        from_address,
        to_address,
        amount_usd
    from {{ source('POLYGON_FLIPSIDE', 'ez_token_transfers') }}
    -- Address comparisons rely on Flipside's contract/from/to address columns being lowercase.
    -- Verified empirically; if Flipside ever changes casing, fees here would silently drop to 0
    -- (the existing dbt_utils.recency / not_null tests on ez_polymarket_metrics would catch it).
    where
        contract_address = '0x2791bca1f2de4661ed88a30c99a7a9449aa84174' -- USDC
        and from_address in (
            '0xe3f18acc55091e2c48d883fc8c8413319d4ab7b0', -- FeeModule
            '0x78769d50be1763ed1ca0d5e878d93f05aabff29e', -- NegRiskFeeModule
            '0x4d97dcd97ec945f40cf65f87097ace5ea0476045', -- Ctf
            '0xd91e80cf2e7be2e162c6513ced06f1dd0da35296', -- NegRiskCtf
            '0xc288480574783bd7615170660d71753378159c47', -- Liquidity Rewards
            '0xc536633ff12ee52e280b2af2594031060c5aaf41'  -- Holding Rewards
        )
        {% if is_incremental() %}
            and block_timestamp >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
)

, v1_daily as (
    select
        date,
        sum(case
            when from_address in (
                '0xe3f18acc55091e2c48d883fc8c8413319d4ab7b0',
                '0x78769d50be1763ed1ca0d5e878d93f05aabff29e',
                '0x4d97dcd97ec945f40cf65f87097ace5ea0476045',
                '0xd91e80cf2e7be2e162c6513ced06f1dd0da35296'
            ) and to_address in (
                '0xf21a25dd01cca63a96adf862f4002d1a186decb2',
                '0xd4aa6f8e91cfea29b66a48ebff523aafbdbbd40c'
            )
            then amount_usd else 0
        end) as taker_fees,
        sum(case
            when from_address = '0xc288480574783bd7615170660d71753378159c47'
            then amount_usd else 0
        end) as liquidity_rewards,
        sum(case
            when from_address = '0xc536633ff12ee52e280b2af2594031060c5aaf41'
            then amount_usd else 0
        end) as holding_rewards
    from transfers
    group by 1
)

-- v2 fees come from the FeeCharged event emitted by the v2 exchange contracts directly,
-- so we sum amounts from on-chain decoded events rather than tracing USDC transfers.
-- No receiver filter (unlike v1) — every FeeCharged emission from the exchange contract
-- IS a protocol fee by definition. v1 needed the receiver filter because USDC transfers
-- from the CTF contracts could be settlements/redemptions, not fees; v2 has explicit
-- semantic events so we can sum unconditionally.
, v2_daily as (
    select
        date(block_timestamp) as date,
        sum(decoded_log:amount::NUMBER / 1e6) as taker_fees,
        0 as liquidity_rewards,
        0 as holding_rewards
    from {{ ref("fact_polygon_decoded_events") }}
    where contract_address in (
            '0xe111180000d2663c0091e4f400237545b87b996b',
            '0xe2222d279d744050d28e00520010520000310f59'
        )
        and event_name = 'FeeCharged'
        and decoded_log_status = TRUE
        -- v2 contracts went live on 2026-04-28; this floor lets the first full-refresh
        -- skip pre-launch micropartitions. Stays in place under incremental too — it's
        -- AND-ed with the trailing-window filter below, not replaced by it.
        and block_timestamp >= '2026-04-28'
        {% if is_incremental() %}
        and block_timestamp >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
    group by 1
)

, daily as (
    select
        date,
        sum(taker_fees) as taker_fees,
        sum(liquidity_rewards) as liquidity_rewards,
        sum(holding_rewards) as holding_rewards
    from (
        select * from v1_daily
        union all
        select * from v2_daily
    )
    group by 1
)

, date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date >= '2026-01-12'
        and date < to_date(sysdate())
        {% if is_incremental() %}
            and date >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
)

select
    date_spine.date
    , coalesce(daily.taker_fees, 0) as fees
    , case
        when date_spine.date >= '2026-01-12'
        then coalesce(daily.taker_fees, 0) * 0.75
        else 0
      end
      - coalesce(daily.liquidity_rewards, 0)
      - coalesce(daily.holding_rewards, 0) as revenue
from date_spine
left join daily using (date)
order by 1
