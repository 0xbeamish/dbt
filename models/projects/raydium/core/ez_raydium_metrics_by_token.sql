{{
    config(
        materialized="table",
        unique_key="date",
        snowflake_warehouse="RAYDIUM",
        database="raydium",
        schema="core",
        alias="ez_metrics_by_token",
        tags=["ez_metrics"],
    )
}}

SELECT 
    date
    , token
    , SUM(dex_volumes) AS spot_volume
FROM {{ ref("fact_xstocks_agg_volumes") }}
WHERE application_id = 'raydium'
GROUP BY 1, 2