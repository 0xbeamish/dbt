{{
    config(
        materialized = 'incremental',
        snowflake_warehouse = 'BLUR',
        database = 'blur',
        schema = 'core',
        alias = 'ez_metrics',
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
        WHERE date BETWEEN '2022-10-17' AND to_date(sysdate())
    )
    , blur_fees AS (
        SELECT *
        FROM {{ ref("fact_blur_fees") }}
    )
    , blur_daus AS (
        SELECT *
        FROM {{ ref("fact_blur_daus") }}
    )
    , blur_daily_txns AS (
        SELECT *
        FROM {{ ref("fact_blur_daily_txns") }}
    )
    , blur_daily_supply AS (
        SELECT *
        FROM {{ ref("fact_blur_daily_supply") }}
    )
    , market_data AS (
        {{ get_coingecko_metrics("blur") }}
    )

SELECT
    date_spine.date
    , 'blur' AS artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume 

    -- Usage Data
    , blur_daus.dau AS nft_dau
    , blur_daus.dau
    , blur_daily_txns.daily_txns AS nft_txns
    , blur_daily_txns.daily_txns AS txns

    -- Fee Data
    , blur_fees.fees AS nft_fees
    , blur_fees.fees AS fees
    , blur_fees.fees AS other_fee_allocation

    -- Supply Data
    , COALESCE(blur_daily_supply.premine_unlocks_native, 0) AS premine_unlocks_native
    , blur_daily_supply.circulating_supply_native

    -- Turnover Metrics
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN blur_daus USING (date)
LEFT JOIN blur_daily_txns USING (date)
LEFT JOIN blur_fees USING (date)
LEFT JOIN blur_daily_supply USING (date)
LEFT JOIN market_data USING (date)
WHERE true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
AND date_spine.date < to_date(sysdate())
ORDER BY date_spine.date DESC
