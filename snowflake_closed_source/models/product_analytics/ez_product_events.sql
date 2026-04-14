{{ config(
    materialized='table',
    tags=['product_analytics'],
    cluster_by=['event_date'],
    snowflake_warehouse='PRODUCT_ANALYTICS',
    database='PRODUCT_ANALYTICS',
    schema='CORE'
) }}

/* ─────────────────────────────────────────────────────────────────────────────
   Unified Events Aggregation
   
   Combines events from:
   - API events (fact_api_events_gold): API calls with metrics/symbols
   - Terminal events (fact_terminal_events): Web app interactions  
   - Sheets events (fact_sheets_events): Excel plugin usage
   ───────────────────────────────────────────────────────────────────────────── */

WITH api_events AS (
    SELECT
        DATE_TRUNC('day', event_ts)::DATE AS event_date,
        email,
        'api' AS event_source,
        'api_call' AS event_type,
        symbols AS symbol,
        metrics AS metric,
        NULL AS url_path,
        1 AS event_count
    FROM {{ ref('fact_api_events_gold') }}
    WHERE email IS NOT NULL
),

terminal_events AS (
    SELECT
        event_date,
        email,
        'terminal' AS event_source,
        CASE 
            WHEN is_pageview THEN 'pageview'
            WHEN is_autocapture THEN 'interaction'
            ELSE 'other'
        END AS event_type,
        NULL AS symbol,
        NULL AS metric,
        url_path,
        1 AS event_count
    FROM {{ ref('fact_terminal_events') }}
    WHERE email IS NOT NULL
),

sheets_events AS (
    SELECT
        event_date,
        USER_ID AS email,  -- USER_ID is email in fact_sheets_events
        'sheets' AS event_source,
        'query' AS event_type,
        symbol,
        metric,
        NULL AS url_path,
        query_count AS event_count
    FROM {{ ref('fact_sheets_events') }}
    WHERE USER_ID IS NOT NULL
),

unified_events AS (
    SELECT * FROM api_events
    UNION ALL
    SELECT * FROM terminal_events  
    UNION ALL
    SELECT * FROM sheets_events
)

SELECT
    event_date,
    email,
    event_source,
    event_type,
    symbol,
    metric,
    url_path,
    SUM(event_count) AS total_events,
    COUNT(*) AS event_records
FROM unified_events
GROUP BY 
    event_date,
    email,
    event_source,
    event_type,
    symbol,
    metric,
    url_path
ORDER BY 
    event_date DESC,
    email,
    event_source,
    total_events DESC
