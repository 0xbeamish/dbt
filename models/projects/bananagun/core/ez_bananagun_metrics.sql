{{
    config(
        materialized='incremental',
        snowflake_warehouse='BANANAGUN',
        database='BANANAGUN',
        schema='core',
        alias='ez_metrics',
        incremental_strategy='merge',
        unique_key='date',
        on_schema_change='append_new_columns',
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH 
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2023-06-02'
    )

    , metrics AS (
        SELECT
            date
            , SUM(trading_volume) AS trading_volume
            , SUM(dau) AS dau
            , SUM(daily_txns) AS daily_txns
            , SUM(fees_usd) AS fees_usd
        FROM {{ ref('fact_bananagun_all_metrics') }}
        GROUP BY date
    )
    , coin_metrics AS (
        SELECT
            date
            , net_supply_change
            , circulating_supply
            , burns
            , gross_emissions
            , pre_mine_unlocks
            , burns_usd
        FROM {{ ref('fact_bananagun_coin_metrics') }}
    )
    , market_data as (
        {{ get_coingecko_metrics('banana-gun') }}
    )

SELECT
    date_spine.date
    , 'bananagun' AS artemis_id
    
    --Standardized Metrics

    -- Market Data
    , market_data.price AS price
    , market_data.market_cap AS market_cap
    , market_data.fdmc AS fdmc
    , market_data.token_volume AS token_volume

    -- Usage Data
    , metrics.dau AS aggregator_dau
    , metrics.dau AS dau
    , metrics.daily_txns AS aggregator_txns
    , metrics.daily_txns AS txns
    , trading_volume as aggregator_volume

    -- Fee Data 
    , metrics.fees_usd AS fees
    , metrics.fees_usd * 0.6 AS treasury_fee_allocation
    , metrics.fees_usd * 0.4 AS tokenholder_fee_allocation
    , coin_metrics.burns * market_data.price AS burned_fee_allocation

    -- Financial Statements
    , metrics.fees_usd * 0.6 AS passive_revenue
    , metrics.fees_usd * 0.4 AS active_revenue
    , COALESCE(metrics.fees_usd, 0) AS revenue

    -- Supply Metrics
    , coin_metrics.circulating_supply AS circulating_supply_native
    , coin_metrics.gross_emissions AS gross_emissions_native
    , coin_metrics.net_supply_change AS net_supply_change_native
    , coin_metrics.pre_mine_unlocks AS premine_unlocks_native
    , coin_metrics.burns AS burns_native

    -- Turnover Metrics
    , market_data.token_turnover_circulating AS token_turnover_circulating
    , market_data.token_turnover_fdv AS token_turnover_fdv
    
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN metrics USING (date)
LEFT JOIN coin_metrics USING (date)
LEFT JOIN market_data USING (date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < to_date(sysdate())
ORDER BY date_spine.date DESC
