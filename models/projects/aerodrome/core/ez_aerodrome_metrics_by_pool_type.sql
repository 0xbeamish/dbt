{{
    config(
        materialized="table",
        database="aerodrome",
        schema="core",
        snowflake_warehouse="AERODROME",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias="ez_metrics_by_pool_type",
    )
}}

WITH aerodrome_data AS (
    SELECT
        DATE
        , CASE WHEN is_stable_pool = TRUE THEN 'stable' ELSE 'volatile' END AS pool_type
        , SUM(volume_usd) AS spot_volume
    FROM {{ ref('fact_aerodrome_swap_volume_per_pair')}}
    GROUP BY 1, 2
)
, date_spine AS (
    {{ custom_date_spine(ctes_list=['aerodrome_data'], column_name='pool_type') }}
)

SELECT
    date_spine.date
    , date_spine.pool_type
    , aerodrome_data.spot_volume
FROM date_spine
LEFT JOIN aerodrome_data
    ON date_spine.date = aerodrome_data.date
    AND date_spine.pool_type = aerodrome_data.pool_type
WHERE {{ filter_null_metrics(['aerodrome_data']) }}
ORDER BY 1 ASC, 3 DESC