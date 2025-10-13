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
    category,
    SUM(txns) AS txns,
    SUM(volume) AS volume,
    SUM(dau) AS dau
FROM {{ ref('fact_titan_metrics') }}
GROUP BY 1, 2
