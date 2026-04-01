{{
    config(
        materialized="incremental",
        snowflake_warehouse="MAGICEDEN",
        database="magiceden",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH magiceden_metrics AS (
    SELECT
        date,
        SUM(trading_volume) AS daily_trading_volume,
        SUM(active_wallets) AS dau, 
        SUM(total_trades) AS txns,
        SUM(total_platform_fees) AS revenue,
        SUM(total_creator_fees) AS supply_side_fees,
        SUM(total_fees_usd) AS fees
    FROM
        {{ ref('fact_magiceden_metrics_by_chain') }}
    GROUP BY
        date
)
, daily_supply_data as (
    SELECT 
        date
        , emissions_native
        , premine_unlocks_native
        , burns_native
        , circulating_supply_native
    FROM {{ ref('fact_magiceden_daily_premine_unlocks') }}
)
, date_spine AS (
    SELECT * 
    FROM {{ ref('dim_date_spine') }}
    WHERE date BETWEEN '2020-03-16' AND TO_DATE(SYSDATE())
)
, market_metrics as (
    {{ get_coingecko_metrics('magic-eden') }}
)

select
    date_spine.date
    , 'magiceden' as artemis_id

    -- Standardized Metrics
    -- Market Metrics
    , market_metrics.price AS price
    , market_metrics.market_cap AS market_cap
    , market_metrics.fdmc AS fdmc
    , market_metrics.token_volume AS token_volume

    -- Usage Data
    , magiceden_metrics.dau AS nft_dau
    , magiceden_metrics.dau AS dau 
    , magiceden_metrics.txns AS nft_txns
    , magiceden_metrics.txns AS txns
    , magiceden_metrics.daily_trading_volume AS nft_volume

    -- Fee Data
    , magiceden_metrics.fees AS fees
    , magiceden_metrics.supply_side_fees AS service_fee_allocation
    , magiceden_metrics.revenue AS treasury_fee_allocation
    
    -- Financial Statements
    , magiceden_metrics.revenue AS passive_revenue
    , magiceden_metrics.revenue AS revenue
    
    -- Turnover Metrics
    , market_metrics.token_turnover_circulating AS token_turnover_circulating
    , market_metrics.token_turnover_fdv AS token_turnover_fdv
    
    -- Supply Metrics
    , daily_supply_data.emissions_native as gross_emissions_native
    , daily_supply_data.premine_unlocks_native as premine_unlocks_native
    , daily_supply_data.burns_native as burns_native
    , daily_supply_data.circulating_supply_native
    
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join market_metrics on date_spine.date = market_metrics.date
left join magiceden_metrics on date_spine.date = magiceden_metrics.date
left join daily_supply_data on date_spine.date = daily_supply_data.date
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
order by date_spine.date