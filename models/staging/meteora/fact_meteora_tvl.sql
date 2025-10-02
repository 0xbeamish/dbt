{{
    config(
        materialized="table",
        snowflake_warehouse="METEORA",
    )
}}

WITH amm_tvl AS (
    SELECT 
        date,
        'amm' AS type,
        SUM(tvl) AS tvl
    FROM {{ ref("fact_meteora_amm_tvl") }}
    GROUP BY 1, 2
)
,dlmm_tvl AS (
    SELECT 
        date,
        'dlmm' AS type,
        SUM(tvl) AS tvl
    FROM {{ ref("fact_meteora_dlmm_tvl") }}
    GROUP BY 1, 2
)
SELECT 
    date,
    type,
    tvl
FROM amm_tvl
LEFT JOIN dlmm_tvl ON amm_tvl.date = dlmm_tvl.date