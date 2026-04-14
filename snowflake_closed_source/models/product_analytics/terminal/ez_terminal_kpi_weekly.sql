{{ config(
    materialized='incremental',
    unique_key='week_start',
    incremental_strategy='merge',
    cluster_by=['week_start'],
    tags=['product_analytics'],
    snowflake_warehouse='PRODUCT_ANALYTICS',
    database='PRODUCT_ANALYTICS',
    schema='CORE'
) }}

-- Calculate weekly aggregations directly from events
WITH weekly_base AS (
    SELECT
        DATE_TRUNC('week', event_date)::DATE AS week_start,
        SESSION_ID,
        DISTINCT_ID,
        IS_PAGEVIEW,
        IS_AUTOCAPTURE,
        EVENT_TS,
        FULL_URL
    FROM {{ ref('fact_terminal_events') }}
    WHERE (
        FULL_URL ILIKE 'https://app.artemisanalytics.com/%'
        OR FULL_URL ILIKE 'https://app.artemis.xyz/%'
    )
    AND event_date <= CURRENT_DATE - 1  -- Complete weeks only
    {% if is_incremental() %}
    AND DATE_TRUNC('week', event_date)::DATE >= (
        SELECT COALESCE(MAX(week_start), '1970-01-01'::DATE) FROM {{ this }}
    )
    {% endif %}
),

session_bounds AS (
    SELECT
        week_start,
        SESSION_ID,
        MIN(EVENT_TS) AS t_start,
        MAX(EVENT_TS) AS t_end,
        COUNT_IF(IS_PAGEVIEW) AS pv_count,
        COUNT_IF(IS_AUTOCAPTURE) AS ac_count
    FROM weekly_base
    WHERE SESSION_ID IS NOT NULL
    GROUP BY week_start, SESSION_ID
),

weekly_sessions AS (
    SELECT
        week_start,
        COUNT(DISTINCT SESSION_ID) AS total_sessions,
        ROUND(AVG(DATEDIFF('second', t_start, t_end)) / 60, 2) AS avg_session_duration_minutes,
        SUM(
            CASE
                WHEN pv_count = 1 AND ac_count = 0 AND DATEDIFF('second', t_start, t_end) < 10
                THEN 1 ELSE 0
            END
        ) AS bounce_sessions
    FROM session_bounds
    GROUP BY week_start
),

-- Calculate weekly pageview and user metrics
pageview_base AS (
    SELECT
        week_start,
        DISTINCT_ID,
        SESSION_ID,
        IS_PAGEVIEW
    FROM weekly_base
    WHERE IS_PAGEVIEW = TRUE
),

weekly_pageviews AS (
    SELECT
        week_start,
        COUNT(*) AS total_pageviews,
        COUNT(DISTINCT DISTINCT_ID) AS weekly_active_users
    FROM pageview_base
    GROUP BY week_start
),

-- Combine session and pageview data
weekly_data AS (
    SELECT
        p.week_start,
        p.weekly_active_users,
        p.total_pageviews,
        s.total_sessions,
        s.avg_session_duration_minutes,
        s.bounce_sessions,
        ROUND(s.bounce_sessions::FLOAT / NULLIF(s.total_sessions, 0) * 100, 2) AS bounce_rate_pct,
        ROUND(p.total_pageviews::FLOAT / NULLIF(s.total_sessions, 0), 2) AS pages_per_session
    FROM weekly_pageviews p
    LEFT JOIN weekly_sessions s ON p.week_start = s.week_start
),

weekly_data_with_lag AS (
    SELECT
        week_start,
        weekly_active_users,
        LAG(weekly_active_users) OVER (ORDER BY week_start) AS prev_weekly_active_users,
        total_sessions,
        LAG(total_sessions) OVER (ORDER BY week_start) AS prev_total_sessions,
        total_pageviews,
        LAG(total_pageviews) OVER (ORDER BY week_start) AS prev_total_pageviews,
        pages_per_session,
        LAG(pages_per_session) OVER (ORDER BY week_start) AS prev_pages_per_session,
        bounce_rate_pct,
        LAG(bounce_rate_pct) OVER (ORDER BY week_start) AS prev_bounce_rate_pct,
        avg_session_duration_minutes,
        LAG(avg_session_duration_minutes) OVER (ORDER BY week_start) AS prev_avg_session_duration_minutes
    FROM weekly_data
)

SELECT
    week_start,
    weekly_active_users AS unique_visitors,
    CASE 
        WHEN prev_weekly_active_users IS NOT NULL AND prev_weekly_active_users > 0
        THEN ROUND(100.0 * (weekly_active_users - prev_weekly_active_users) / prev_weekly_active_users, 2)
        ELSE NULL
    END AS unique_visitors_wow_pct,
    total_sessions AS total_visits,
    CASE 
        WHEN prev_total_sessions IS NOT NULL AND prev_total_sessions > 0
        THEN ROUND(100.0 * (total_sessions - prev_total_sessions) / prev_total_sessions, 2)
        ELSE NULL
    END AS total_visits_wow_pct,
    total_pageviews,
    CASE 
        WHEN prev_total_pageviews IS NOT NULL AND prev_total_pageviews > 0
        THEN ROUND(100.0 * (total_pageviews - prev_total_pageviews) / prev_total_pageviews, 2)
        ELSE NULL
    END AS total_pageviews_wow_pct,
    pages_per_session AS views_per_visit,
    CASE 
        WHEN prev_pages_per_session IS NOT NULL AND prev_pages_per_session > 0
        THEN ROUND(100.0 * (pages_per_session - prev_pages_per_session) / prev_pages_per_session, 2)
        ELSE NULL
    END AS views_per_visit_wow_pct,
    bounce_rate_pct AS bounce_rate_pct,
    CASE 
        WHEN prev_bounce_rate_pct IS NOT NULL AND prev_bounce_rate_pct > 0
        THEN ROUND(100.0 * (bounce_rate_pct - prev_bounce_rate_pct) / prev_bounce_rate_pct, 2)
        ELSE NULL
    END AS bounce_rate_pct_wow_pct,
    avg_session_duration_minutes AS visit_duration_minutes,
    CASE 
        WHEN prev_avg_session_duration_minutes IS NOT NULL AND prev_avg_session_duration_minutes > 0
        THEN ROUND(100.0 * (avg_session_duration_minutes - prev_avg_session_duration_minutes) / prev_avg_session_duration_minutes, 2)
        ELSE NULL
    END AS visit_duration_minutes_wow_pct
FROM weekly_data_with_lag
ORDER BY week_start


