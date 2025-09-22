{{
    config(
        materialized="table",
        snowflake_warehouse="TITAN",
        database="TITAN",
        schema="core",
        alias="ez_metrics_by_category",
        tags=["ez_metrics"]
    )
}}


SELECT 
    date,
    CASE 
        WHEN LOWER(swap_program) LIKE '%raydium%' THEN 'raydium'
        WHEN LOWER(swap_program) LIKE '%orca%' THEN 'orca'
        WHEN LOWER(swap_program) LIKE '%phoenix%' THEN 'phoenix'
        WHEN LOWER(swap_program) LIKE '%pancake%' THEN 'pancakeswap'
        WHEN LOWER(swap_program) LIKE '%meteora%' THEN 'meteora'
        WHEN LOWER(swap_program) LIKE '%lifinity%' THEN 'lifinity'
        ELSE 'other'
    END AS category,
    SUM(txns) AS txns,
    SUM(volume) AS volume,
    SUM(dau) AS dau
FROM {{ ref('fact_titan_metrics') }}
GROUP BY 1, 2
