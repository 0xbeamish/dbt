{{ config(
    materialized='table',
    tags=['product_analytics'],
    snowflake_warehouse='PRODUCT_ANALYTICS',
    database='PRODUCT_ANALYTICS',
    schema='CORE'
) }}

/* ─────────────────────────────
   1.  Parse the request + pull API-key
   ───────────────────────────── */
WITH parsed AS (
    SELECT
        f.ID,
        f.EVENT_TS,
        f.HTTP_URL,
        PARSE_URL('https://dummy' || f.HTTP_URL , 1)                       AS url,     -- url is VARIANT
        REGEXP_SUBSTR(                                                     -- extract once so JOIN can see it
            PARSE_URL('https://dummy' || f.HTTP_URL , 1):query::STRING,
            'APIKey=([^&]+)', 1, 1, 'e', 1
        )                                                                  AS api_key
    FROM {{ ref('fact_api_events_silver') }} f
),

/* ─────────────────────────────
   2.  Add the user e-mail via API-key and split symbols
   ───────────────────────────── */
base_events AS (
    SELECT
        p.EVENT_TS AS event_ts,
        su.STYTCH_EMAIL                                          AS email,
        REGEXP_SUBSTR(p.url:query::STRING, 'symbols=([^&]+)',   1,1,'e',1) AS symbols_raw,
        SPLIT_PART(p.url:path::STRING, '/', 2)                  AS metrics_raw,
        REGEXP_SUBSTR(p.url:query::STRING, 'startDate=([^&]+)', 1,1,'e',1) AS start_date,
        REGEXP_SUBSTR(p.url:query::STRING, 'endDate=([^&]+)',   1,1,'e',1) AS end_date
    FROM parsed p
    LEFT JOIN (
        SELECT 
            ARTEMIS_SHEETS_API_KEY,
            STYTCH_EMAIL
        FROM {{ source('artemis_replicated', 'core_stytchuser') }}
        QUALIFY ROW_NUMBER() OVER (PARTITION BY ARTEMIS_SHEETS_API_KEY ORDER BY STYTCH_EMAIL) = 1
    ) su ON p.api_key = su.ARTEMIS_SHEETS_API_KEY      -- key match
    WHERE REGEXP_SUBSTR(p.url:query::STRING, 'symbols=([^&]+)', 1,1,'e',1) IS NOT NULL
),

/* ─────────────────────────────
   3.  Split symbols into individual rows
   ───────────────────────────── */
symbols_split AS (
    SELECT
        event_ts,
        email,
        TRIM(symbols.value) AS symbols,
        metrics_raw,
        start_date,
        end_date
    FROM base_events,
    LATERAL SPLIT_TO_TABLE(symbols_raw, ',') symbols
    WHERE TRIM(symbols.value) != ''
),

/* ─────────────────────────────
   4.  Split metrics into individual rows
   ───────────────────────────── */
metrics_split AS (
    SELECT
        event_ts,
        email,
        symbols,
        TRIM(metrics.value) AS metrics,
        start_date,
        end_date
    FROM symbols_split,
    LATERAL SPLIT_TO_TABLE(metrics_raw, ',') metrics
    WHERE TRIM(metrics.value) != ''
)

SELECT
    event_ts,
    email,
    symbols,
    metrics,
    start_date,
    end_date
FROM metrics_split

