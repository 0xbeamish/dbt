{{
    config(
        materialized='incremental',
        snowflake_warehouse='DERIVE',
        database='derive',
        schema='core',
        alias='ez_metrics',
        incremental_strategy='merge',
        unique_key='date',
        on_schema_change='append_new_columns',
        merge_update_columns=var('backfill_columns', []),
        merge_exclude_columns=['created_on'] if not var('backfill_columns', []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=['ez_metrics', 'ai_agent_enabled', 'production']
    )
}}

/*
Derive Protocol Metrics — built from first principles.
- Derive (formerly Lyra Finance) is a decentralized options and perpetuals protocol
- Built on Derive L2 (OP Stack rollup on Optimism)
- Data sources:
  - Trading stats (fees, volume, trades, OI): Derive public API (api.lyra.finance)
  - TVL: Native on-chain vault balances via forward_filled_address_balances macro
  - Market data: CoinGecko token 'derive' (DRV)

TODO: Unique traders (DAU) may be available via:
  https://app.derive.xyz/api/stats/traders?market=all&instrument=all&view=daily&endTime=...&duration=...
  This endpoint likely returns unique trader counts. Needs investigation + extraction to add dau metric.
*/

{% set backfill_date = var("backfill_date", None) %}

with derive_tvl as (
    select
        date,
        sum(balance) as tvl
    from {{ ref('fact_derive_optimism_tvl') }}
    group by date
)
, options_stats as (
    select
        date,
        daily_notional_volume as options_notional_volume,
        daily_premium_volume as options_premium_volume,
        daily_fees as options_fees,
        daily_trades as options_trades,
        open_interest as options_open_interest
    from {{ ref('fact_derive_trading_stats') }}
    where instrument_name = 'OPTION'
)
, perp_stats as (
    select
        date,
        daily_notional_volume as perp_volume,
        daily_premium_volume as perp_premium_volume,
        daily_fees as perp_fees,
        daily_trades as perp_trades,
        open_interest as perp_open_interest
    from {{ ref('fact_derive_trading_stats') }}
    where instrument_name = 'PERP'
)
, historical_oi as (
    -- One-time ingest from DefiLlama (Oct 2025 - Mar 2026). Not refreshed.
    select
        date::date as date,
        open_interest
    from {{ ref('derive_historical_open_interest') }}
)
, derive_market_data as (
    {{ get_coingecko_metrics('derive') }}
)
, date_spine as (
    select
        date
    from {{ ref("dim_date_spine") }}
    where date >= '2023-11-01'
    and date < to_date(sysdate())
)

select
    date_spine.date
    , 'derive' as app
    , 'DeFi' as category

    -- Market Metrics
    , derive_market_data.price
    , derive_market_data.market_cap
    , derive_market_data.fdmc
    , derive_market_data.token_volume

    -- TVL (on-chain vault balances)
    , derive_tvl.tvl

    -- Fee Metrics (from native Derive API)
    , coalesce(options_stats.options_fees, 0) + coalesce(perp_stats.perp_fees, 0) as fees
    , options_stats.options_fees
    , perp_stats.perp_fees

    -- Volume Metrics
    , options_stats.options_notional_volume as options_volume
    , options_stats.options_premium_volume
    , perp_stats.perp_volume
    , coalesce(options_stats.options_trades, 0) + coalesce(perp_stats.perp_trades, 0) as txns

    -- Open Interest (DefiLlama one-time seed, Oct 2025 - Mar 2026)
    -- NOTE: /public/statistics open_interest is unreliable (returns partial data).
    -- TODO: Build proper daily OI extraction using get_ticker summed across all instruments.
    , historical_oi.open_interest

    -- Other Metrics
    , derive_market_data.token_turnover_circulating
    , derive_market_data.token_turnover_fdv

    -- Timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join derive_tvl using (date)
left join options_stats using (date)
left join perp_stats using (date)
left join historical_oi using (date)
left join derive_market_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
