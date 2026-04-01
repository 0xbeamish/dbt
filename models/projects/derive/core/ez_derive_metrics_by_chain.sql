{{
    config(
        materialized='table',
        snowflake_warehouse='DERIVE',
        database='derive',
        schema='core',
        alias='ez_metrics_by_chain',
        group="ez_metrics",
        tags=['ez_metrics', 'ai_agent_enabled', 'production']
    )
}}

/*
Derive Metrics by Chain — built from first principles.
- TVL: On-chain vault balances on Optimism
- Trading stats: Derive public API (options + perps on Derive L2)
*/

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
    select
        date::date as date,
        open_interest
    from {{ ref('derive_historical_open_interest') }}
)
, derive_market_data as (
    {{ get_coingecko_metrics('derive') }}
)

select
    derive_tvl.date
    , 'derive' as artemis_id
    , 'derive' as chain

    -- Market Metrics
    , derive_market_data.price
    , derive_market_data.market_cap
    , derive_market_data.fdmc
    , derive_market_data.token_volume

    -- TVL
    , derive_tvl.tvl

    -- Fee Metrics
    , coalesce(options_stats.options_fees, 0) + coalesce(perp_stats.perp_fees, 0) as fees
    , options_stats.options_fees
    , perp_stats.perp_fees

    -- Volume Metrics
    , options_stats.options_notional_volume as options_volume
    , options_stats.options_premium_volume
    , perp_stats.perp_volume
    , coalesce(options_stats.options_trades, 0) + coalesce(perp_stats.perp_trades, 0) as txns

    -- Open Interest (DefiLlama one-time seed, Oct 2025 - Mar 2026)
    , historical_oi.open_interest

    -- Other Metrics
    , derive_market_data.token_turnover_circulating
    , derive_market_data.token_turnover_fdv
from derive_tvl
left join options_stats using (date)
left join perp_stats using (date)
left join historical_oi using (date)
left join derive_market_data using (date)
where derive_tvl.date < to_date(sysdate())
