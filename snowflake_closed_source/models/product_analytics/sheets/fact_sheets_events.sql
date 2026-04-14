{{ config(
    materialized='incremental',
    unique_key=['event_date', 'USER_ID', 'metric', 'symbol'],
    cluster_by=['event_date'],
    incremental_strategy='merge',
    tags=['product_analytics'],
    snowflake_warehouse='PRODUCT_ANALYTICS',
    database='PRODUCT_ANALYTICS',
    schema='CORE'
) }}

/* daily count of every metric-symbol pair each user queried */
WITH parsed AS (
    SELECT
        DATE_TRUNC('day', CLIENT_EVENT_TIME)::DATE       AS event_date,
        USER_ID,
        m.value::STRING                                   AS metric,
        s.value::STRING                                   AS symbol
    FROM {{ source('amplitude', 'events_466200') }} e,
         LATERAL FLATTEN(INPUT => e.EVENT_PROPERTIES:metrics)  m,
         LATERAL FLATTEN(INPUT => e.EVENT_PROPERTIES:symbols)  s
    {% if is_incremental() %}
    -- Only process new data since last run
    WHERE CLIENT_EVENT_TIME >= (
        SELECT COALESCE(MAX(event_date), '1970-01-01'::DATE)
        FROM {{ this }}
    )
    {% endif %}
)

SELECT
    event_date,
    USER_ID,
    metric,
    symbol,
    COUNT(*) AS query_count
FROM parsed
GROUP BY
    event_date, USER_ID, metric, symbol
ORDER BY
    event_date, USER_ID, metric, symbol 