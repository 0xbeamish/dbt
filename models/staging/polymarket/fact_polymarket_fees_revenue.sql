{{
    config(
        materialized="incremental",
        snowflake_warehouse="POLYMARKET",
        unique_key="date",
        incremental_strategy="merge"
    )
}}

with transfers as (
    select
        trunc(block_timestamp, 'day') as date,
        lower(from_address) as from_address,
        lower(to_address) as to_address,
        amount_usd
    from {{ source('POLYGON_FLIPSIDE', 'ez_token_transfers') }}
    where
        lower(contract_address) = lower('0x2791Bca1f2de4661ED88A30C99A7a9449Aa84174') -- USDC
        and (
            lower(from_address) in (
                lower('0xE3f18aCc55091e2c48d883fc8C8413319d4Ab7b0'), -- FeeModule
                lower('0x78769D50Be1763ed1CA0D5E878D93f05aabff29e'), -- NegRiskFeeModule
                lower('0x4D97DCd97eC945f40cF65F87097ACe5EA0476045'), -- Ctf
                lower('0xd91E80cF2E7be2e162c6513ceD06f1dD0dA35296'), -- NegRiskCtf
                lower('0xc288480574783BD7615170660d71753378159c47'), -- Liquidity Rewards
                lower('0xC536633Ff12ee52e280b2aF2594031060C5aAf41')  -- Holding Rewards
            )
        )
        {% if is_incremental() %}
            and block_timestamp >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
)

, daily as (
    select
        date,
        sum(case
            when from_address in (
                lower('0xE3f18aCc55091e2c48d883fc8C8413319d4Ab7b0'),
                lower('0x78769D50Be1763ed1CA0D5E878D93f05aabff29e'),
                lower('0x4D97DCd97eC945f40cF65F87097ACe5EA0476045'),
                lower('0xd91E80cF2E7be2e162c6513ceD06f1dD0dA35296')
            ) and to_address in (
                lower('0xf21a25DD01ccA63A96adF862F4002d1A186DecB2'),
                lower('0xd4AA6F8E91cFEa29B66A48ebfF523AaFBdbbd40c')
            )
            then amount_usd else 0
        end) as taker_fees,
        sum(case
            when from_address = lower('0xc288480574783BD7615170660d71753378159c47')
            then amount_usd else 0
        end) as liquidity_rewards,
        sum(case
            when from_address = lower('0xC536633Ff12ee52e280b2aF2594031060C5aAf41')
            then amount_usd else 0
        end) as holding_rewards
    from transfers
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
