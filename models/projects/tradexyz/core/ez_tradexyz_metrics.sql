{{
    config(
        materialized="incremental",
        snowflake_warehouse="TRADEXYZ",
        database="TRADEXYZ",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key=["date"],
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH
    date_spine AS (
        SELECT date_spine.date
        FROM {{ ref('dim_date_spine') }} date_spine
        WHERE date_spine.date >= '2025-10-13'
            AND date_spine.date < TO_DATE(SYSDATE())
    )
    , aggregated AS (
        SELECT
            date
            , MAX(perp_dau) AS perp_dau
            , SUM(perp_txns) AS perp_txns
            , SUM(perp_fees) AS perp_fees
            , SUM(perp_volume) AS perp_volume
            , SUM(open_interest) AS open_interest
        FROM {{ ref('fact_tradexyz_metrics') }}
        GROUP BY 1
    )
    , market_share_data AS (
        SELECT
            date
            , volume_market_share
            , cumulative_xyz_volume
        FROM {{ ref('fact_tradexyz_market_share') }}
    )
    -- Weekend = Friday after 4pm ET through Sunday before 6pm ET (TradFi closed hours)
    , weekend_volume_data AS (
        SELECT
            trade_timestamp::date AS date
            , SUM(CASE
                WHEN DAYOFWEEK(CONVERT_TIMEZONE('UTC', 'America/New_York', trade_timestamp)) = 5
                    AND HOUR(CONVERT_TIMEZONE('UTC', 'America/New_York', trade_timestamp)) >= 16
                    THEN price * size / 2
                WHEN DAYOFWEEK(CONVERT_TIMEZONE('UTC', 'America/New_York', trade_timestamp)) = 6
                    THEN price * size / 2
                WHEN DAYOFWEEK(CONVERT_TIMEZONE('UTC', 'America/New_York', trade_timestamp)) = 0
                    AND HOUR(CONVERT_TIMEZONE('UTC', 'America/New_York', trade_timestamp)) < 18
                    THEN price * size / 2
                ELSE 0
            END) AS weekend_perp_volume
        FROM {{ ref('fact_hyperliquid_perp_trades') }}
        WHERE base_asset ILIKE 'xyz:%'
        GROUP BY 1
    )

SELECT
    date_spine.date
    , 'tradexyz' as artemis_id
    , aggregated.perp_dau AS perp_dau
    , aggregated.perp_txns AS perp_txns
    , aggregated.perp_fees AS perp_fees
    -- Market Deployers earn 50% of the trading fees
    , aggregated.perp_fees * 0.5 AS perp_revenue
    , aggregated.perp_fees * 0.5 AS revenue
    , aggregated.perp_volume AS perp_volume
    , aggregated.open_interest AS open_interest
    , weekend_volume_data.weekend_perp_volume

    -- market share metrics
    , market_share_data.volume_market_share
    , market_share_data.cumulative_xyz_volume

    -- timestamp columns
    , sysdate() AS created_on
    , sysdate() AS modified_on
FROM date_spine
LEFT JOIN aggregated
    ON date_spine.date = aggregated.date
LEFT JOIN market_share_data
    ON date_spine.date = market_share_data.date
LEFT JOIN weekend_volume_data
    ON date_spine.date = weekend_volume_data.date
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < TO_DATE(SYSDATE())

