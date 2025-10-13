{{
    config(
        materialized="table",
        snowflake_warehouse="TITAN",
        database="TITAN",
        schema="core",
        alias="ez_metrics_by_token",
        tags=["ez_metrics"]
    )
}}


WITH ranked AS (
    SELECT 
        date,
        token,
        SUM(txns) AS txns,
        SUM(volume) AS volume,
        SUM(dau) AS dau,
    FROM {{ ref('fact_titan_metrics') }}
    GROUP BY 1, 2
)
SELECT
    date,
    token,
    SUM(txns) AS txns,
    SUM(volume) AS volume,
    SUM(dau) AS dau
FROM ranked
GROUP BY 1, 2
ORDER BY date, volume DESC

