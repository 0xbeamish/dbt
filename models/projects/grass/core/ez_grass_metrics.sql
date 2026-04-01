{{
    config(
        materialized="incremental",
        snowflake_warehouse="GRASS",
        database="grass",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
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
        WHERE date between '2024-10-28' and to_date(sysdate())
    )
    , data_collected AS (
        SELECT
            date
            , data_collected_tb
        FROM {{ ref("fact_grass_data_scraped") }}
    )
    , market_data AS (
        {{ get_coingecko_metrics("grass") }}
    )

SELECT
    date_spine.date
    , 'grass' AS artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Turnover Data
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- Bespoke Data
    , data_collected.data_collected_tb

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN data_collected USING (date)
LEFT JOIN market_data USING (date)
WHERE true
{{ ez_metrics_incremental("date_spine.date", backfill_date, custom_healing_days=10) }}
AND date_spine.date < to_date(sysdate())

