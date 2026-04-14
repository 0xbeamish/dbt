{{ config(
    materialized='incremental',
    unique_key='event_date',
    incremental_strategy='merge',
    cluster_by=['event_date'],
    tags=['product_analytics'],
    snowflake_warehouse='PRODUCT_ANALYTICS',
    database='PRODUCT_ANALYTICS',
    schema='CORE'
) }}

WITH session_bounds AS (
    SELECT
        EVENT_DATE,
        SESSION_ID,
        MIN(EVENT_TS) AS t_start,
        MAX(EVENT_TS) AS t_end,
        COUNT_IF(IS_PAGEVIEW) AS pv_count,
        COUNT_IF(IS_AUTOCAPTURE) AS ac_count
    FROM {{ ref('fact_terminal_events') }}
    WHERE SESSION_ID IS NOT NULL
        AND (
            FULL_URL ILIKE 'https://app.artemisanalytics.com/%'
            OR FULL_URL ILIKE 'https://app.artemis.xyz/%'
        )
        {% if is_incremental() %}
        AND EVENT_DATE >= (
            SELECT COALESCE(MAX(event_date), '1970-01-01'::DATE)
            FROM {{ this }}
        )
        {% endif %}
    GROUP BY EVENT_DATE, SESSION_ID
),

daily_sessions AS (
    SELECT
        EVENT_DATE,
        COUNT(DISTINCT SESSION_ID) AS total_sessions,
        ROUND(AVG(DATEDIFF('second', t_start, t_end)) / 60, 2) AS avg_session_duration_minutes,
        SUM(
            CASE
                WHEN pv_count = 1 AND ac_count = 0 AND DATEDIFF('second', t_start, t_end) < 10
                THEN 1 ELSE 0
            END
        ) AS bounce_sessions
    FROM session_bounds
    GROUP BY EVENT_DATE
),

base AS (
    SELECT
        EVENT_DATE,
        DISTINCT_ID,
        SESSION_ID,
        IS_PAGEVIEW
    FROM {{ ref('fact_terminal_events') }}
    WHERE IS_PAGEVIEW = TRUE
        AND (
            FULL_URL ILIKE 'https://app.artemisanalytics.com/%'
            OR FULL_URL ILIKE 'https://app.artemis.xyz/%'
        )
),

aggregated AS (
    SELECT
        EVENT_DATE,
        COUNT(*) AS total_pageviews,
        COUNT(DISTINCT DISTINCT_ID) AS daily_active_users
    FROM base
    GROUP BY EVENT_DATE
)

SELECT
    a.EVENT_DATE,
    a.total_pageviews,
    a.daily_active_users,
    s.total_sessions,
    s.avg_session_duration_minutes,
    s.bounce_sessions,
    ROUND(s.bounce_sessions::FLOAT / NULLIF(s.total_sessions, 0) * 100, 2) AS bounce_rate_pct,
    ROUND(a.total_pageviews::FLOAT / NULLIF(s.total_sessions, 0), 2) AS pages_per_session,
    ROUND(a.total_pageviews::FLOAT / NULLIF(a.daily_active_users, 0), 2) AS pages_per_user
FROM aggregated a
LEFT JOIN daily_sessions s ON a.EVENT_DATE = s.EVENT_DATE
ORDER BY a.EVENT_DATE