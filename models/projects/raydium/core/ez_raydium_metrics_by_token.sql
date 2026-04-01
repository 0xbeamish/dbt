{{
    config(
        materialized="table",
        unique_key="date",
        snowflake_warehouse="RAYDIUM",
        database="raydium",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with raydium_volumes as (
    SELECT 
        date
        , token
        , SUM(dex_volumes) AS spot_volume
    FROM {{ ref("fact_xstocks_agg_volumes") }}
    WHERE application_id = 'raydium'
    GROUP BY 1, 2
)
, date_spine AS (
    {{ custom_date_spine(ctes_list=['raydium_volumes'], column_name='token') }}
)

SELECT
    date_spine.date
    , date_spine.token
    , raydium_volumes.spot_volume
FROM date_spine
LEFT JOIN raydium_volumes
    ON date_spine.date = raydium_volumes.date
    AND date_spine.token = raydium_volumes.token
WHERE {{ filter_null_metrics(['raydium_volumes']) }}