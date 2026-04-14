{{ config(
    materialized='incremental',
    unique_key=['event_date'],
    incremental_strategy='merge',
    cluster_by=['event_date'],
    tags=['product_analytics'],
    snowflake_warehouse='PRODUCT_ANALYTICS',
    database='PRODUCT_ANALYTICS',
    schema='CORE'
) }}

/* daily count of events and unique users for ez sheets analytics */
SELECT
    event_date,
    SUM(query_count) AS event_count,  -- Use SUM(query_count) to count actual queries, not just metric-symbol combinations
    COUNT(DISTINCT USER_ID) AS unique_users
FROM {{ ref('fact_sheets_events') }}
{% if is_incremental() %}
-- Only process new data since last run
WHERE event_date >= (
    SELECT COALESCE(MAX(event_date), '1970-01-01'::DATE)
    FROM {{ this }}
)
{% endif %}
GROUP BY event_date
ORDER BY event_date
