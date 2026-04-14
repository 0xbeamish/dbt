{{ config(
    materialized='table',
    cluster_by=['event_date'],
    tags=['product_analytics'],
    snowflake_warehouse='PRODUCT_ANALYTICS',
    database='PRODUCT_ANALYTICS',
    schema='CORE'
) }}

SELECT
    DATE(event_ts) AS event_date,
    COUNT(DISTINCT email) AS dau,
    COUNT(*) AS total_events
FROM {{ ref('fact_api_events_gold') }}
WHERE email IS NOT NULL
GROUP BY DATE(event_ts)
ORDER BY event_date
