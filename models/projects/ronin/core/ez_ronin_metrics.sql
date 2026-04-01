{{
    config(
        materialized="incremental",
        snowflake_warehouse="RONIN",
        database="ronin",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH 
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2021-11-01'
        AND date < to_date(sysdate())
    )
    , supply_data AS (
        SELECT
            date,
            revenue,
            max_supply_native,
            total_supply_native,
            issued_supply_native,
            circulating_supply_native
        FROM {{ ref("fact_ronin_supply_data") }}
    )
    , ronin_dex_volumes AS (
        SELECT 
            date
            , daily_volume AS dex_volumes
            , daily_volume_adjusted AS adjusted_dex_volumes
        FROM {{ ref("fact_ronin_daily_dex_volumes") }}
    )
    , market_data AS ({{ get_coingecko_metrics("ronin") }})
select
    date_spine.date
    , 'ronin' AS artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Usage Data
    , ronin_dex_volumes.dex_volumes AS chain_spot_volume
    , ronin_dex_volumes.adjusted_dex_volumes AS chain_spot_volume_adjusted

    -- Supply Data
    , supply_data.max_supply_native
    , supply_data.total_supply_native
    , supply_data.issued_supply_native as outstanding_supply_native
    , supply_data.circulating_supply_native

    -- Financial Data
    , supply_data.revenue as passive_revenue
    , supply_data.revenue

    -- Turnover Data
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN ronin_dex_volumes USING (date)
LEFT JOIN market_data USING (date)
LEFT JOIN supply_data USING (date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < to_date(sysdate())

