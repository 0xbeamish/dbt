{{
    config(
        materialized="table",
        snowflake_warehouse="RAYDIUM",
        database="raydium",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

-- Full Raydium per-token rollup, replacing the previous xstocks-only implementation.
-- Mirrors the protocol-level filter from fact_raydium_trading_volumes (non_base_tvl >= 5000)
-- so that SUM(spot_volume) across tokens reconciles to ez_raydium_metrics.SPOT_VOLUME.
-- Token attribution = token_in (swap_from_mint), matching the Balancer by-token convention
-- documented in SpotDEX_Column_Mappings_2026-05-13.md.

-- fact_raydium_tvl is built off forward_filled_address_balances, which emits:
--   balance = balance_native * price  (already USD, forward-filled across dates)
-- so we sum `balance` directly as the USD TVL with no re-pricing. The
-- protocol-level fact_raydium_trading_volumes uses the same `balance` column
-- for its non_base_tvl >= 5000 filter, so the trade-side filter here matches
-- and SUM(spot_volume) per day reconciles to ez_raydium_metrics.SPOT_VOLUME.
with token_tvl as (
    select
        date
        , case
            when contract_address = 'solana:5eykt4usfv8p8njdtrepy1vzqkqzkvdp:native'
            then 'so11111111111111111111111111111111111111112'
            else contract_address
        end as token_address
        , sum(coalesce(balance, 0)) as token_tvl_usd
    from {{ ref("fact_raydium_tvl") }}
    group by 1, 2
)

, asset_symbols as (
    select
        lower(token_address) as token_address
        , max(symbol) as symbol
    from {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_asset_metadata') }}
    group by 1
)

, base_tokens as (
    select lower(token) as token
    from (
        values
            ('So11111111111111111111111111111111111111112'),
            ('EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v'),
            ('Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB')
    ) as t(token)
)

, trades_with_tvl as (
    select
        t.block_timestamp::date as date
        , t.swapper
        , t.fact_swaps_id
        , lower(t.swap_from_mint) as token_in_address
        , coalesce(t.swap_from_amount_usd, t.swap_to_amount_usd, 0) as trade_usd
        , case
            when lower(t.swap_from_mint) in (select token from base_tokens)
            then coalesce(tvl_to.token_tvl_usd, 0)
            when lower(t.swap_to_mint) in (select token from base_tokens)
            then coalesce(tvl_from.token_tvl_usd, 0)
            else least(coalesce(tvl_from.token_tvl_usd, 0), coalesce(tvl_to.token_tvl_usd, 0))
        end as non_base_tvl
    from {{ ref("fact_raydium_trades") }} t
    left join token_tvl tvl_from
        on tvl_from.token_address = lower(t.swap_from_mint)
        and tvl_from.date = t.block_timestamp::date
    left join token_tvl tvl_to
        on tvl_to.token_address = lower(t.swap_to_mint)
        and tvl_to.date = t.block_timestamp::date
    where
        t.swap_from_amount_usd > 0
        and t.swap_to_amount_usd > 0
        -- Same sanity filter as fact_raydium_trading_volumes: drop swaps where the
        -- two sides differ by >10x in USD (price-feed noise / wash-trade artifacts).
        and abs(
            ln(coalesce(nullif(t.swap_from_amount_usd, 0), 1)) / ln(10)
            - ln(coalesce(nullif(t.swap_to_amount_usd, 0), 1)) / ln(10)
        ) < 1
        and t.block_timestamp::date >= date('2022-04-22')
)

-- Resolve token_in_address -> symbol at the swap-row grain so that downstream
-- aggregations are done once per (date, symbol). Resolving symbol first and then
-- summing pre-aggregated counts overcounts distinct swappers whenever multiple
-- token mints resolve to the same symbol (e.g., wrapped USDC variants).
, trades_with_symbol as (
    select
        t.date
        , t.swapper
        , upper(coalesce(a.symbol, t.token_in_address)) as token
        , t.trade_usd
    from trades_with_tvl t
    left join asset_symbols a
        on a.token_address = t.token_in_address
    where t.non_base_tvl >= 5000
)

, swap_metrics as (
    select
        date
        , token
        , sum(trade_usd) as spot_volume
        , count(*) as spot_txns
        , count(distinct swapper) as spot_dau
    from trades_with_symbol
    group by 1, 2
)

, tvl_metrics as (
    select
        t.date
        , upper(coalesce(a.symbol, t.token_address)) as token
        , sum(t.token_tvl_usd) as tvl
    from token_tvl t
    left join asset_symbols a
        on a.token_address = t.token_address
    group by 1, 2
)

, date_token_spine as (
    select
        ds.date
        , dim.token
    from {{ ref('dim_date_spine') }} ds
    cross join (
        select distinct token from swap_metrics where token is not null
        union
        select distinct token from tvl_metrics where token is not null
    ) dim
    where ds.date >= '2022-04-22'
      and ds.date < to_date(sysdate())
)

select
    dts.date
    , 'raydium' as artemis_id
    , dts.token

    --Usage Data
    , sm.spot_dau as spot_dau
    , sm.spot_dau as dau
    , sm.spot_txns as spot_txns
    , sm.spot_txns as txns
    , tm.tvl as tvl
    , sm.spot_volume as spot_volume

from date_token_spine dts
left join swap_metrics sm
    on dts.date = sm.date
    and dts.token = sm.token
left join tvl_metrics tm
    on dts.date = tm.date
    and dts.token = tm.token
where dts.token is not null
    and {{ filter_null_metrics(['sm', 'tm']) }}
order by 1 desc
