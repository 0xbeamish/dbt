{{
    config(
        materialized="table",
        snowflake_warehouse="ONDO",
        database="ondo",
        schema="core",
        alias="ez_metrics_by_pool_type",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

-- This dimension model is comparing primary (on-platform) and secondary(off-platform / defi) stats for Ondo GM tokenized stocks
WITH primary_stats AS (
    SELECT
        date,
        spot_volume,
        spot_txns,
        spot_dau
    FROM {{ ref("fact_ondo_gm_fundamentals") }}
)

, secondary_stats AS (
    SELECT
        date
        , spot_volume
        , spot_txns
        , spot_dau
    FROM {{ ref("fact_ondo_trading_volumes") }}
)

, all_data as (
    SELECT date, 'ondo_gm' as pool_type FROM primary_stats
    UNION
    SELECT date, 'dex' as pool_type FROM secondary_stats
)

, date_spine as (
    {{ custom_date_spine(
        ctes_list=['all_data'],
        column_name='pool_type'
    ) }}
)

SELECT
    date_spine.date
    , date_spine.pool_type
    , CASE
        WHEN date_spine.pool_type = 'ondo_gm' THEN primary_stats.spot_volume
        ELSE secondary_stats.spot_volume
      END AS spot_volume
    , CASE
        WHEN date_spine.pool_type = 'ondo_gm' THEN primary_stats.spot_txns
        ELSE secondary_stats.spot_txns
      END AS spot_txns
    , CASE
        WHEN date_spine.pool_type = 'ondo_gm' THEN primary_stats.spot_dau
        ELSE secondary_stats.spot_dau
      END AS spot_dau
FROM date_spine
LEFT JOIN primary_stats ON date_spine.date = primary_stats.date AND date_spine.pool_type = 'ondo_gm'
LEFT JOIN secondary_stats ON date_spine.date = secondary_stats.date AND date_spine.pool_type = 'dex'
WHERE {{ filter_null_metrics(['primary_stats', 'secondary_stats']) }}