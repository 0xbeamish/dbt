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
        ROW_NUMBER() OVER (PARTITION BY date ORDER BY SUM(volume) DESC) AS rnk
    FROM {{ ref('fact_titan_metrics') }}
    GROUP BY 1, 2
)
SELECT
    date,
    CASE 
        WHEN rnk <= 10 AND token IS NOT NULL THEN token
        ELSE 'Other'
    END AS token,
    SUM(txns) AS txns,
    SUM(volume) AS volume,
    SUM(dau) AS dau
FROM ranked
GROUP BY 1, 2
ORDER BY date, volume DESC

