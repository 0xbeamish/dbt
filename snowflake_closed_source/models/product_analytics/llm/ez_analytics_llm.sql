{{ config(
    materialized='table',
    snowflake_warehouse='PRODUCT_ANALYTICS',
    database='PRODUCT_ANALYTICS',
    schema='CORE'
) }}

/*
  ez_analytics_llm
  Purpose: Single weekly, LLM-friendly analytics model that composes:
    - API weekly usage (events, WAU, top metrics/symbols, trending)
    - Sheets weekly usage (events, WAU, top metrics/symbols, trending)
    - Terminal weekly usage (WAU, pageview breakdowns, retention, growth accounting)
    - Terminal weekly events (summed from daily pageviews)
    - Top users by surface
    - Week-over-Week deltas for key totals and by surface

  Inputs (via ref):
    - ez_api_metrics_weekly
    - ez_sheets_weekly
    - ez_terminal_weekly
    - ez_terminal_daily (summed to weekly)
    - ez_analytics_users
*/

WITH api AS (
    SELECT
        week_start                                AS week_start,
        event_count                               AS api_events,
        wau                                        AS api_wau,
        top10_metrics_json                        AS api_top_metrics,
        top10_symbols_json                        AS api_top_symbols,
        top10_trending_metrics_json               AS api_trending_metrics,
        top10_trending_symbols_json               AS api_trending_symbols,
        users_per_metric_changes_json             AS api_users_per_metric_changes,
        users_per_symbol_changes_json             AS api_users_per_symbol_changes
    FROM {{ ref('ez_api_metrics_weekly') }}
),

-- API user churn analysis (track individual emails due to small user base)
api_users_current_week AS (
    SELECT DISTINCT
        DATE_TRUNC('week', event_ts)::DATE AS week_start,
        email
    FROM {{ ref('fact_api_events_gold') }}
    WHERE email IS NOT NULL
),

api_users_previous_week AS (
    SELECT DISTINCT
        DATE_TRUNC('week', event_ts)::DATE + INTERVAL '1 WEEK' AS week_start,
        email
    FROM {{ ref('fact_api_events_gold') }}
    WHERE email IS NOT NULL
),

api_user_churn_analysis AS (
    SELECT
        COALESCE(curr.week_start, prev.week_start) AS week_start,
        
        -- Current week active users
        ARRAY_AGG(DISTINCT CASE WHEN curr.email IS NOT NULL THEN curr.email END) AS api_active_users,
        
        -- Users who churned (were active last week but not this week)
        ARRAY_AGG(DISTINCT CASE WHEN prev.email IS NOT NULL AND curr.email IS NULL THEN prev.email END) AS api_churned_users,
        
        -- New users (active this week but not last week)
        ARRAY_AGG(DISTINCT CASE WHEN curr.email IS NOT NULL AND prev.email IS NULL THEN curr.email END) AS api_new_users,
        
        -- Counts for easy access
        COUNT(DISTINCT curr.email) AS api_active_user_count,
        COUNT(DISTINCT CASE WHEN prev.email IS NOT NULL AND curr.email IS NULL THEN prev.email END) AS api_churned_user_count,
        COUNT(DISTINCT CASE WHEN curr.email IS NOT NULL AND prev.email IS NULL THEN curr.email END) AS api_new_user_count
        
    FROM api_users_current_week curr
    FULL OUTER JOIN api_users_previous_week prev ON curr.week_start = prev.week_start AND curr.email = prev.email
    GROUP BY COALESCE(curr.week_start, prev.week_start)
),

sheets AS (
    SELECT
        week_start                                AS week_start,
        event_count                               AS sheets_events,
        unique_users                              AS sheets_wau,
        top10_metrics_json                        AS sheets_top_metrics,
        top10_symbols_json                        AS sheets_top_symbols,
        top10_trending_metrics_json               AS sheets_trending_metrics,
        top10_trending_symbols_json               AS sheets_trending_symbols,
        users_per_metric_changes_json             AS sheets_users_per_metric_changes,
        users_per_symbol_changes_json             AS sheets_users_per_symbol_changes
    FROM {{ ref('ez_sheets_weekly') }}
),

terminal_weekly AS (
    SELECT
        week_start,
        WAU                                        AS terminal_wau,
        pageviews_by_path                          AS terminal_pageviews_by_path,
        top_protocols                              AS terminal_top_protocols,
        growth_accounting                          AS terminal_growth_accounting
    FROM {{ ref('ez_terminal_weekly') }}
),

terminal_events_weekly AS (
    SELECT
        DATE_TRUNC('week', TO_DATE(event_date))::DATE AS week_start,
        SUM(total_pageviews)                          AS terminal_events
    FROM {{ ref('ez_terminal_daily') }}
    GROUP BY 1
),

-- Removed top_users CTE - no longer needed as we're removing top user lists

all_weeks AS (
    SELECT week_start FROM api
    UNION SELECT week_start FROM sheets
    UNION SELECT week_start FROM terminal_weekly
    UNION SELECT week_start FROM terminal_events_weekly
    UNION SELECT week_start FROM api_user_churn_analysis
),

joined AS (
    SELECT
        w.week_start,
        a.api_events,
        a.api_wau,
        s.sheets_events,
        s.sheets_wau,
        te.terminal_events,
        tw.terminal_wau,

        /* JSON for API */
        a.api_top_metrics,
        a.api_top_symbols,
        a.api_trending_metrics,
        a.api_trending_symbols,
        a.api_users_per_metric_changes,
        a.api_users_per_symbol_changes,

        /* JSON for Sheets */
        s.sheets_top_metrics,
        s.sheets_top_symbols,
        s.sheets_trending_metrics,
        s.sheets_trending_symbols,
        s.sheets_users_per_metric_changes,
        s.sheets_users_per_symbol_changes,

        /* Terminal breakdowns */
        tw.terminal_pageviews_by_path,
        tw.terminal_top_protocols,
        tw.terminal_growth_accounting,

        /* API user churn tracking */
        uca.api_active_users,
        uca.api_churned_users,
        uca.api_new_users,
        uca.api_active_user_count,
        uca.api_churned_user_count,
        uca.api_new_user_count
    FROM all_weeks w
    LEFT JOIN api                 a  ON w.week_start = a.week_start
    LEFT JOIN sheets              s  ON w.week_start = s.week_start
    LEFT JOIN terminal_events_weekly te ON w.week_start = te.week_start
    LEFT JOIN terminal_weekly     tw ON w.week_start = tw.week_start
    LEFT JOIN api_user_churn_analysis uca ON w.week_start = uca.week_start
),

with_totals AS (
    SELECT
        week_start,
        COALESCE(api_events, 0)                        AS api_events,
        COALESCE(sheets_events, 0)                     AS sheets_events,
        COALESCE(terminal_events, 0)                   AS terminal_events,
        (COALESCE(api_events, 0)
         + COALESCE(sheets_events, 0)
         + COALESCE(terminal_events, 0))               AS total_events,

        api_wau,
        sheets_wau,
        terminal_wau
    FROM joined
),

-- Enhanced engagement metrics (moved after normalization to enable median-based normalization)

-- Historical baselines for surface distribution
historical_baselines AS (
    SELECT
        -- Calculate historical average event distribution across all available data
        AVG(t.api_events::FLOAT / NULLIF(t.api_events + t.sheets_events + t.terminal_events, 0)) AS hist_avg_api_share,
        AVG(t.sheets_events::FLOAT / NULLIF(t.api_events + t.sheets_events + t.terminal_events, 0)) AS hist_avg_sheets_share,
        AVG(t.terminal_events::FLOAT / NULLIF(t.api_events + t.sheets_events + t.terminal_events, 0)) AS hist_avg_terminal_share,
        
        -- Calculate historical volatility (standard deviation) for each surface
        STDDEV(t.api_events::FLOAT / NULLIF(t.api_events + t.sheets_events + t.terminal_events, 0)) AS hist_std_api_share,
        STDDEV(t.sheets_events::FLOAT / NULLIF(t.api_events + t.sheets_events + t.terminal_events, 0)) AS hist_std_sheets_share,
        STDDEV(t.terminal_events::FLOAT / NULLIF(t.api_events + t.sheets_events + t.terminal_events, 0)) AS hist_std_terminal_share
    FROM with_totals t
    WHERE (t.api_events + t.sheets_events + t.terminal_events) > 100 -- Only include weeks with meaningful volume
),

-- Cross-surface user behavior patterns with historical context
cross_surface_analysis AS (
    SELECT
        j.week_start,
        
        -- Current week surface shares
        t.api_events::FLOAT / NULLIF(t.api_events + t.sheets_events + t.terminal_events, 0) AS current_api_share,
        t.sheets_events::FLOAT / NULLIF(t.api_events + t.sheets_events + t.terminal_events, 0) AS current_sheets_share,
        t.terminal_events::FLOAT / NULLIF(t.api_events + t.sheets_events + t.terminal_events, 0) AS current_terminal_share,
        
        -- Historical baseline context from all data
        hb.hist_avg_api_share,
        hb.hist_avg_sheets_share,
        hb.hist_avg_terminal_share,
        
        -- Deviations from historical norm (percentage points)
        ROUND(100 * (t.api_events::FLOAT / NULLIF(t.api_events + t.sheets_events + t.terminal_events, 0) - hb.hist_avg_api_share), 2) AS api_share_deviation_pp,
        ROUND(100 * (t.sheets_events::FLOAT / NULLIF(t.api_events + t.sheets_events + t.terminal_events, 0) - hb.hist_avg_sheets_share), 2) AS sheets_share_deviation_pp,
        ROUND(100 * (t.terminal_events::FLOAT / NULLIF(t.api_events + t.sheets_events + t.terminal_events, 0) - hb.hist_avg_terminal_share), 2) AS terminal_share_deviation_pp,
        
        -- Surface concentration index (0-100, higher = more concentrated) - unchanged
        CASE 
            WHEN (t.api_events + t.sheets_events + t.terminal_events) > 0 THEN
                ROUND(100 * GREATEST(
                    t.api_events::FLOAT / (t.api_events + t.sheets_events + t.terminal_events),
                    t.sheets_events::FLOAT / (t.api_events + t.sheets_events + t.terminal_events),
                    t.terminal_events::FLOAT / (t.api_events + t.sheets_events + t.terminal_events)
                ), 1)
            ELSE NULL 
        END AS surface_concentration_index,
        
        -- Portfolio health score based on historical baselines (not 33% assumption)
        CASE 
            WHEN (t.api_events + t.sheets_events + t.terminal_events) > 0 THEN
                ROUND(100 * (1 - ABS(hb.hist_avg_api_share - t.api_events::FLOAT / (t.api_events + t.sheets_events + t.terminal_events)) -
                             ABS(hb.hist_avg_sheets_share - t.sheets_events::FLOAT / (t.api_events + t.sheets_events + t.terminal_events)) -
                             ABS(hb.hist_avg_terminal_share - t.terminal_events::FLOAT / (t.api_events + t.sheets_events + t.terminal_events))), 1)
            ELSE NULL 
        END AS surface_portfolio_health_score,
        
        -- Leading indicators
        CASE 
            WHEN LAG(t.terminal_wau, 2) OVER (ORDER BY j.week_start) > 0 THEN
                ROUND(100 * (t.terminal_wau::FLOAT - LAG(t.terminal_wau, 2) OVER (ORDER BY j.week_start)) / 
                      LAG(t.terminal_wau, 2) OVER (ORDER BY j.week_start), 1)
            ELSE NULL 
        END AS terminal_wau_2week_velocity,
        
        CASE 
            WHEN LAG(t.api_wau, 2) OVER (ORDER BY j.week_start) > 0 THEN
                ROUND(100 * (t.api_wau::FLOAT - LAG(t.api_wau, 2) OVER (ORDER BY j.week_start)) / 
                      LAG(t.api_wau, 2) OVER (ORDER BY j.week_start), 1)
            ELSE NULL 
        END AS api_wau_2week_velocity
        
    FROM joined j
    JOIN with_totals t USING (week_start)
    CROSS JOIN historical_baselines hb
),

all_data_for_stats AS (
    SELECT * FROM with_totals
),

-- Compute global percentiles, 4-week baselines, and normalized indices per surface
normalization_stats AS (
    SELECT
        week_start,
        api_events,
        sheets_events,
        terminal_events,
        api_wau,
        sheets_wau,
        terminal_wau,

        /* 4-week trailing baselines (exclude current week) */
        AVG(api_events) OVER (ORDER BY week_start ROWS BETWEEN 4 PRECEDING AND 1 PRECEDING)      AS api_avg_prev4,
        AVG(sheets_events) OVER (ORDER BY week_start ROWS BETWEEN 4 PRECEDING AND 1 PRECEDING)   AS sheets_avg_prev4,
        AVG(terminal_events) OVER (ORDER BY week_start ROWS BETWEEN 4 PRECEDING AND 1 PRECEDING) AS terminal_avg_prev4,

        /* Events per user for normalization */
        api_events::FLOAT / NULLIF(api_wau, 0)           AS api_events_per_user_calc,
        sheets_events::FLOAT / NULLIF(sheets_wau, 0)     AS sheets_events_per_user_calc,
        terminal_events::FLOAT / NULLIF(terminal_wau, 0) AS terminal_events_per_user_calc,

        /* Global percentiles for robust min-max and robust z (IQR-based) */
        PERCENTILE_CONT(0.10) WITHIN GROUP (ORDER BY api_events)        OVER () AS api_p10,
        PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY api_events)        OVER () AS api_p50,
        PERCENTILE_CONT(0.90) WITHIN GROUP (ORDER BY api_events)        OVER () AS api_p90,
        PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY api_events)        OVER () AS api_p25,
        PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY api_events)        OVER () AS api_p75,

        PERCENTILE_CONT(0.10) WITHIN GROUP (ORDER BY sheets_events)     OVER () AS sheets_p10,
        PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY sheets_events)     OVER () AS sheets_p50,
        PERCENTILE_CONT(0.90) WITHIN GROUP (ORDER BY sheets_events)     OVER () AS sheets_p90,
        PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY sheets_events)     OVER () AS sheets_p25,
        PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY sheets_events)     OVER () AS sheets_p75,

        PERCENTILE_CONT(0.10) WITHIN GROUP (ORDER BY terminal_events)   OVER () AS terminal_p10,
        PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY terminal_events)   OVER () AS terminal_p50,
        PERCENTILE_CONT(0.90) WITHIN GROUP (ORDER BY terminal_events)   OVER () AS terminal_p90,
        PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY terminal_events)   OVER () AS terminal_p25,
        PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY terminal_events)   OVER () AS terminal_p75,

        /* Percentiles for WAU */
        PERCENTILE_CONT(0.10) WITHIN GROUP (ORDER BY api_wau)           OVER () AS api_wau_p10,
        PERCENTILE_CONT(0.90) WITHIN GROUP (ORDER BY api_wau)           OVER () AS api_wau_p90,
        PERCENTILE_CONT(0.10) WITHIN GROUP (ORDER BY sheets_wau)        OVER () AS sheets_wau_p10,
        PERCENTILE_CONT(0.90) WITHIN GROUP (ORDER BY sheets_wau)        OVER () AS sheets_wau_p90,
        PERCENTILE_CONT(0.10) WITHIN GROUP (ORDER BY terminal_wau)      OVER () AS terminal_wau_p10,
        PERCENTILE_CONT(0.90) WITHIN GROUP (ORDER BY terminal_wau)      OVER () AS terminal_wau_p90,

        /* Percentiles for events-per-user */
        PERCENTILE_CONT(0.10) WITHIN GROUP (ORDER BY api_events::FLOAT / NULLIF(api_wau, 0))        OVER () AS api_epu_p10,
        PERCENTILE_CONT(0.90) WITHIN GROUP (ORDER BY api_events::FLOAT / NULLIF(api_wau, 0))        OVER () AS api_epu_p90,
        PERCENTILE_CONT(0.10) WITHIN GROUP (ORDER BY sheets_events::FLOAT / NULLIF(sheets_wau, 0))  OVER () AS sheets_epu_p10,
        PERCENTILE_CONT(0.90) WITHIN GROUP (ORDER BY sheets_events::FLOAT / NULLIF(sheets_wau, 0))  OVER () AS sheets_epu_p90,
        PERCENTILE_CONT(0.10) WITHIN GROUP (ORDER BY terminal_events::FLOAT / NULLIF(terminal_wau, 0)) OVER () AS terminal_epu_p10,
        PERCENTILE_CONT(0.90) WITHIN GROUP (ORDER BY terminal_events::FLOAT / NULLIF(terminal_wau, 0)) OVER () AS terminal_epu_p90
    FROM all_data_for_stats
),

normalized_measures AS (
    SELECT
        week_start,

        /* Percentile-bounded min-max normalization for events (0..1, clamped) */
        LEAST(1.0, GREATEST(0.0, (api_events::FLOAT      - api_p10)      / NULLIF(api_p90      - api_p10, 0)))      AS api_events_norm,
        LEAST(1.0, GREATEST(0.0, (sheets_events::FLOAT   - sheets_p10)   / NULLIF(sheets_p90   - sheets_p10, 0)))   AS sheets_events_norm,
        LEAST(1.0, GREATEST(0.0, (terminal_events::FLOAT - terminal_p10) / NULLIF(terminal_p90 - terminal_p10, 0))) AS terminal_events_norm,

        /* 4-week indexed events (baseline=100) */
        ROUND(100 * api_events::FLOAT      / NULLIF(api_avg_prev4, 0), 1)       AS api_events_index_4w,
        ROUND(100 * sheets_events::FLOAT   / NULLIF(sheets_avg_prev4, 0), 1)    AS sheets_events_index_4w,
        ROUND(100 * terminal_events::FLOAT / NULLIF(terminal_avg_prev4, 0), 1)  AS terminal_events_index_4w,

        /* Robust z using IQR approximation: 0.7413 * (x - median) / IQR */
        ROUND((api_events::FLOAT      - api_p50)      / NULLIF(0.7413 * NULLIF(api_p75      - api_p25, 0), 0), 2) AS api_events_robust_z,
        ROUND((sheets_events::FLOAT   - sheets_p50)   / NULLIF(0.7413 * NULLIF(sheets_p75   - sheets_p25, 0), 0), 2) AS sheets_events_robust_z,
        ROUND((terminal_events::FLOAT - terminal_p50) / NULLIF(0.7413 * NULLIF(terminal_p75 - terminal_p25, 0), 0), 2) AS terminal_events_robust_z,

        /* Normalized WAU (0..1) */
        LEAST(1.0, GREATEST(0.0, (api_wau::FLOAT      - api_wau_p10)      / NULLIF(api_wau_p90      - api_wau_p10, 0)))      AS api_wau_norm,
        LEAST(1.0, GREATEST(0.0, (sheets_wau::FLOAT   - sheets_wau_p10)   / NULLIF(sheets_wau_p90   - sheets_wau_p10, 0)))   AS sheets_wau_norm,
        LEAST(1.0, GREATEST(0.0, (terminal_wau::FLOAT - terminal_wau_p10) / NULLIF(terminal_wau_p90 - terminal_wau_p10, 0))) AS terminal_wau_norm,

        /* Normalized events per user (0..1) */
        LEAST(1.0, GREATEST(0.0, (api_events_per_user_calc      - api_epu_p10)      / NULLIF(api_epu_p90      - api_epu_p10, 0)))      AS api_events_per_user_norm,
        LEAST(1.0, GREATEST(0.0, (sheets_events_per_user_calc   - sheets_epu_p10)   / NULLIF(sheets_epu_p90   - sheets_epu_p10, 0)))   AS sheets_events_per_user_norm,
        LEAST(1.0, GREATEST(0.0, (terminal_events_per_user_calc - terminal_epu_p10) / NULLIF(terminal_epu_p90 - terminal_epu_p10, 0))) AS terminal_events_per_user_norm,

        /* Equal-weight surface health (0..100) from normalized components */
        ROUND(100 * (LEAST(1.0, GREATEST(0.0, (api_events::FLOAT            - api_p10)     / NULLIF(api_p90     - api_p10, 0)))
              + LEAST(1.0, GREATEST(0.0, (api_wau::FLOAT                   - api_wau_p10) / NULLIF(api_wau_p90 - api_wau_p10, 0)))
              + LEAST(1.0, GREATEST(0.0, (api_events_per_user_calc        - api_epu_p10)  / NULLIF(api_epu_p90 - api_epu_p10, 0)))) / 3, 1) AS api_surface_health_score_norm,

        ROUND(100 * (LEAST(1.0, GREATEST(0.0, (sheets_events::FLOAT        - sheets_p10)  / NULLIF(sheets_p90  - sheets_p10, 0)))
              + LEAST(1.0, GREATEST(0.0, (sheets_wau::FLOAT               - sheets_wau_p10) / NULLIF(sheets_wau_p90 - sheets_wau_p10, 0)))
              + LEAST(1.0, GREATEST(0.0, (sheets_events_per_user_calc     - sheets_epu_p10) / NULLIF(sheets_epu_p90 - sheets_epu_p10, 0)))) / 3, 1) AS sheets_surface_health_score_norm,

        ROUND(100 * (LEAST(1.0, GREATEST(0.0, (terminal_events::FLOAT     - terminal_p10) / NULLIF(terminal_p90 - terminal_p10, 0)))
              + LEAST(1.0, GREATEST(0.0, (terminal_wau::FLOAT             - terminal_wau_p10) / NULLIF(terminal_wau_p90 - terminal_wau_p10, 0)))
              + LEAST(1.0, GREATEST(0.0, (terminal_events_per_user_calc   - terminal_epu_p10) / NULLIF(terminal_epu_p90 - terminal_epu_p10, 0)))) / 3, 1) AS terminal_surface_health_score_norm
    FROM normalization_stats
),

-- Median events-per-user per surface across all available history
epu_medians AS (
    SELECT
        PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY api_events::FLOAT      / NULLIF(api_wau, 0))      AS api_epu_median,
        PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY sheets_events::FLOAT   / NULLIF(sheets_wau, 0))   AS sheets_epu_median,
        PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY terminal_events::FLOAT / NULLIF(terminal_wau, 0)) AS terminal_epu_median
    FROM all_data_for_stats
),

-- Engagement metrics using EPU normalized to the median per surface
engagement_analysis AS (
    WITH ratios AS (
        SELECT
            j.week_start,
            
            -- User cohort analysis
            CASE 
                WHEN j.terminal_growth_accounting IS NOT NULL 
                THEN j.terminal_growth_accounting:new::INT 
                ELSE 0 
            END AS terminal_new_users,
            CASE 
                WHEN j.terminal_growth_accounting IS NOT NULL 
                THEN j.terminal_growth_accounting:returning::INT 
                ELSE 0 
            END AS terminal_returning_users,
            CASE 
                WHEN j.terminal_growth_accounting IS NOT NULL 
                THEN j.terminal_growth_accounting:resurrecting::INT 
                ELSE 0 
            END AS terminal_resurrecting_users,

            -- Raw events-per-user per surface
            t.api_events::FLOAT / NULLIF(t.api_wau, 0)           AS api_epu,
            t.sheets_events::FLOAT / NULLIF(t.sheets_wau, 0)     AS sheets_epu,
            t.terminal_events::FLOAT / NULLIF(t.terminal_wau, 0) AS terminal_epu
        FROM joined j
        JOIN with_totals t USING (week_start)
    )
    SELECT
        r.week_start,
        
        -- Cohorts
        r.terminal_new_users,
        r.terminal_returning_users,
        r.terminal_resurrecting_users,

        -- Engagement quality scores normalized to median EPU per surface
        CASE 
            WHEN r.api_epu IS NOT NULL THEN
                LEAST(100, GREATEST(0, 
                    -- Volume: normalize EPU to median (cap 2x) and map to 0..60
                    (LEAST(2.0, GREATEST(0.0, r.api_epu / NULLIF(m.api_epu_median, 0))) * 60)
                    + (COALESCE(ARRAY_SIZE(OBJECT_KEYS(COALESCE(j.api_top_metrics, OBJECT_CONSTRUCT()))), 0) * 2) -- Diversity
                    + (CASE WHEN t.api_events > LAG(t.api_events) OVER (ORDER BY r.week_start) THEN 10 ELSE 0 END) -- Growth bonus
                ))
            ELSE 0 
        END AS api_engagement_quality_score,
        
        CASE 
            WHEN r.sheets_epu IS NOT NULL THEN
                LEAST(100, GREATEST(0,
                    -- Volume: normalize EPU to median (cap 2x) and map to 0..40
                    (LEAST(2.0, GREATEST(0.0, r.sheets_epu / NULLIF(m.sheets_epu_median, 0))) * 40)
                    + (COALESCE(ARRAY_SIZE(OBJECT_KEYS(COALESCE(j.sheets_top_metrics, OBJECT_CONSTRUCT()))), 0) * 3) -- Diversity
                    + (CASE WHEN t.sheets_events > LAG(t.sheets_events) OVER (ORDER BY r.week_start) THEN 15 ELSE 0 END) -- Growth bonus
                ))
            ELSE 0 
        END AS sheets_engagement_quality_score,
        
        CASE 
            WHEN r.terminal_epu IS NOT NULL THEN
                LEAST(100, GREATEST(0,
                    -- Volume: normalize EPU to median (cap 2x) and map to 0..50
                    (LEAST(2.0, GREATEST(0.0, r.terminal_epu / NULLIF(m.terminal_epu_median, 0))) * 50)
                    + (CASE WHEN t.terminal_wau > LAG(t.terminal_wau) OVER (ORDER BY r.week_start) THEN 20 ELSE 0 END) -- User growth bonus
                    + (CASE WHEN COALESCE(r.terminal_new_users, 0) > 100 THEN 10 ELSE 0 END) -- New user acquisition bonus
                ))
            ELSE 0 
        END AS terminal_engagement_quality_score
        
    FROM ratios r
    CROSS JOIN epu_medians m
    JOIN joined j USING (week_start)
    JOIN with_totals t USING (week_start)
),

with_deltas AS (
    SELECT
        j.week_start,

        /* Totals and WAU (coalesced from with_totals) */
        t.total_events,
        t.api_events,
        t.sheets_events,
        t.terminal_events,
        t.api_wau,
        t.sheets_wau,
        t.terminal_wau,

        /* JSON for API */
        j.api_top_metrics,
        j.api_top_symbols,
        j.api_trending_metrics,
        j.api_trending_symbols,
        j.api_users_per_metric_changes,
        j.api_users_per_symbol_changes,

        /* JSON for Sheets */
        j.sheets_top_metrics,
        j.sheets_top_symbols,
        j.sheets_trending_metrics,
        j.sheets_trending_symbols,
        j.sheets_users_per_metric_changes,
        j.sheets_users_per_symbol_changes,

        /* Terminal breakdowns */
        j.terminal_pageviews_by_path,
        j.terminal_top_protocols,
        j.terminal_growth_accounting,

        /* API user churn tracking */
        j.api_active_users,
        j.api_churned_users,
        j.api_new_users,
        j.api_active_user_count,
        j.api_churned_user_count,
        j.api_new_user_count,

        /* Enhanced user cohort metrics */
        ea.terminal_new_users,
        ea.terminal_returning_users,
        ea.terminal_resurrecting_users,
        
        /* Engagement quality scores */
        ea.api_engagement_quality_score,
        ea.sheets_engagement_quality_score,
        ea.terminal_engagement_quality_score,
        
        /* Cross-surface intelligence */
        csa.surface_concentration_index,
        csa.surface_portfolio_health_score,
        csa.terminal_wau_2week_velocity,
        csa.api_wau_2week_velocity,
        
        /* Historical baseline context */
        ROUND(100 * csa.hist_avg_api_share, 2) AS historical_avg_api_share_pct,
        ROUND(100 * csa.hist_avg_sheets_share, 2) AS historical_avg_sheets_share_pct,
        ROUND(100 * csa.hist_avg_terminal_share, 2) AS historical_avg_terminal_share_pct,
        csa.api_share_deviation_pp,
        csa.sheets_share_deviation_pp,
        csa.terminal_share_deviation_pp,

        /* Event shares (0-100%) and WoW share changes (pp) */
        ROUND(100 * t.api_events::FLOAT      / NULLIF(t.total_events, 0), 2) AS api_event_share_pct,
        ROUND(100 * t.sheets_events::FLOAT   / NULLIF(t.total_events, 0), 2) AS sheets_event_share_pct,
        ROUND(100 * t.terminal_events::FLOAT / NULLIF(t.total_events, 0), 2) AS terminal_event_share_pct,

        ROUND( (100 * t.api_events::FLOAT      / NULLIF(t.total_events, 0))
             - (100 * LAG(t.api_events) OVER (ORDER BY j.week_start)::FLOAT / NULLIF(LAG(t.total_events) OVER (ORDER BY j.week_start), 0)), 2) AS wow_api_event_share_pp_change,
        ROUND( (100 * t.sheets_events::FLOAT   / NULLIF(t.total_events, 0))
             - (100 * LAG(t.sheets_events) OVER (ORDER BY j.week_start)::FLOAT / NULLIF(LAG(t.total_events) OVER (ORDER BY j.week_start), 0)), 2) AS wow_sheets_event_share_pp_change,
        ROUND( (100 * t.terminal_events::FLOAT / NULLIF(t.total_events, 0))
             - (100 * LAG(t.terminal_events) OVER (ORDER BY j.week_start)::FLOAT / NULLIF(LAG(t.total_events) OVER (ORDER BY j.week_start), 0)), 2) AS wow_terminal_event_share_pp_change,

        /* Contribution to total events delta (%) */
        CASE 
            WHEN (t.total_events - LAG(t.total_events) OVER (ORDER BY j.week_start)) = 0 OR LAG(t.total_events) OVER (ORDER BY j.week_start) IS NULL THEN NULL
            ELSE ROUND(100 * (t.api_events - LAG(t.api_events) OVER (ORDER BY j.week_start))
                       / NULLIF(t.total_events - LAG(t.total_events) OVER (ORDER BY j.week_start), 0), 1)
        END AS api_contribution_to_total_delta_pct,
        CASE 
            WHEN (t.total_events - LAG(t.total_events) OVER (ORDER BY j.week_start)) = 0 OR LAG(t.total_events) OVER (ORDER BY j.week_start) IS NULL THEN NULL
            ELSE ROUND(100 * (t.sheets_events - LAG(t.sheets_events) OVER (ORDER BY j.week_start))
                       / NULLIF(t.total_events - LAG(t.total_events) OVER (ORDER BY j.week_start), 0), 1)
        END AS sheets_contribution_to_total_delta_pct,
        CASE 
            WHEN (t.total_events - LAG(t.total_events) OVER (ORDER BY j.week_start)) = 0 OR LAG(t.total_events) OVER (ORDER BY j.week_start) IS NULL THEN NULL
            ELSE ROUND(100 * (t.terminal_events - LAG(t.terminal_events) OVER (ORDER BY j.week_start))
                       / NULLIF(t.total_events - LAG(t.total_events) OVER (ORDER BY j.week_start), 0), 1)
        END AS terminal_contribution_to_total_delta_pct,

        /* Equal-weight composite from engagement quality (0..100) */
        CASE 
            WHEN (CASE WHEN ea.api_engagement_quality_score IS NOT NULL THEN 1 ELSE 0 END
                + CASE WHEN ea.sheets_engagement_quality_score IS NOT NULL THEN 1 ELSE 0 END
                + CASE WHEN ea.terminal_engagement_quality_score IS NOT NULL THEN 1 ELSE 0 END) = 0
            THEN NULL
            ELSE ROUND((COALESCE(ea.api_engagement_quality_score, 0)
                      + COALESCE(ea.sheets_engagement_quality_score, 0)
                      + COALESCE(ea.terminal_engagement_quality_score, 0))
                      / NULLIF((CASE WHEN ea.api_engagement_quality_score IS NOT NULL THEN 1 ELSE 0 END
                               + CASE WHEN ea.sheets_engagement_quality_score IS NOT NULL THEN 1 ELSE 0 END
                               + CASE WHEN ea.terminal_engagement_quality_score IS NOT NULL THEN 1 ELSE 0 END), 0), 1)
        END AS platform_health_composite_equal_weight,

        /* Normalized measures and indices from history-aware stats */
        nm.api_events_norm,
        nm.sheets_events_norm,
        nm.terminal_events_norm,
        nm.api_events_index_4w,
        nm.sheets_events_index_4w,
        nm.terminal_events_index_4w,
        nm.api_events_robust_z,
        nm.sheets_events_robust_z,
        nm.terminal_events_robust_z,
        nm.api_wau_norm,
        nm.sheets_wau_norm,
        nm.terminal_wau_norm,
        nm.api_events_per_user_norm,
        nm.sheets_events_per_user_norm,
        nm.terminal_events_per_user_norm,
        nm.api_surface_health_score_norm,
        nm.sheets_surface_health_score_norm,
        nm.terminal_surface_health_score_norm,
        ROUND((COALESCE(nm.api_surface_health_score_norm, 0)
             + COALESCE(nm.sheets_surface_health_score_norm, 0)
             + COALESCE(nm.terminal_surface_health_score_norm, 0))
             / NULLIF((CASE WHEN nm.api_surface_health_score_norm IS NOT NULL THEN 1 ELSE 0 END
                    + CASE WHEN nm.sheets_surface_health_score_norm IS NOT NULL THEN 1 ELSE 0 END
                    + CASE WHEN nm.terminal_surface_health_score_norm IS NOT NULL THEN 1 ELSE 0 END), 0), 1) AS platform_surface_health_composite_norm,

        /* Calculated insights - events per user ratios */
        ROUND(t.api_events::FLOAT / NULLIF(t.api_wau, 0), 1) AS api_events_per_user,
        ROUND(t.sheets_events::FLOAT / NULLIF(t.sheets_wau, 0), 1) AS sheets_events_per_user,
        ROUND(t.terminal_events::FLOAT / NULLIF(t.terminal_wau, 0), 1) AS terminal_events_per_user,

        /* Top trending items (simplified from JSON) - Note: These columns are already OBJECT type */
        CASE 
            WHEN j.api_trending_metrics IS NOT NULL AND ARRAY_SIZE(OBJECT_KEYS(j.api_trending_metrics)) > 0 
            THEN OBJECT_KEYS(j.api_trending_metrics)[0]::STRING 
            ELSE NULL 
        END AS top_trending_api_metric,
        CASE 
            WHEN j.api_trending_metrics IS NOT NULL AND ARRAY_SIZE(OBJECT_KEYS(j.api_trending_metrics)) > 0 
            THEN j.api_trending_metrics[OBJECT_KEYS(j.api_trending_metrics)[0]]:pct_increase::FLOAT 
            ELSE NULL 
        END AS top_trending_api_metric_change,
        CASE 
            WHEN j.api_trending_symbols IS NOT NULL AND ARRAY_SIZE(OBJECT_KEYS(j.api_trending_symbols)) > 0 
            THEN OBJECT_KEYS(j.api_trending_symbols)[0]::STRING 
            ELSE NULL 
        END AS top_trending_api_symbol,
        CASE 
            WHEN j.api_trending_symbols IS NOT NULL AND ARRAY_SIZE(OBJECT_KEYS(j.api_trending_symbols)) > 0 
            THEN j.api_trending_symbols[OBJECT_KEYS(j.api_trending_symbols)[0]]:pct_increase::FLOAT 
            ELSE NULL 
        END AS top_trending_api_symbol_change,
        CASE 
            WHEN j.sheets_trending_metrics IS NOT NULL AND ARRAY_SIZE(OBJECT_KEYS(j.sheets_trending_metrics)) > 0 
            THEN OBJECT_KEYS(j.sheets_trending_metrics)[0]::STRING 
            ELSE NULL 
        END AS top_trending_sheets_metric,
        CASE 
            WHEN j.sheets_trending_metrics IS NOT NULL AND ARRAY_SIZE(OBJECT_KEYS(j.sheets_trending_metrics)) > 0 
            THEN j.sheets_trending_metrics[OBJECT_KEYS(j.sheets_trending_metrics)[0]]:pct_increase::FLOAT 
            ELSE NULL 
        END AS top_trending_sheets_metric_change,
        CASE 
            WHEN j.sheets_trending_symbols IS NOT NULL AND ARRAY_SIZE(OBJECT_KEYS(j.sheets_trending_symbols)) > 0 
            THEN OBJECT_KEYS(j.sheets_trending_symbols)[0]::STRING 
            ELSE NULL 
        END AS top_trending_sheets_symbol,
        CASE 
            WHEN j.sheets_trending_symbols IS NOT NULL AND ARRAY_SIZE(OBJECT_KEYS(j.sheets_trending_symbols)) > 0 
            THEN j.sheets_trending_symbols[OBJECT_KEYS(j.sheets_trending_symbols)[0]]:pct_increase::FLOAT 
            ELSE NULL 
        END AS top_trending_sheets_symbol_change,

        /* WoW deltas with heuristic caps to prevent extreme outliers */
        (t.total_events - LAG(t.total_events) OVER (ORDER BY j.week_start))               AS wow_total_events_change,
        CASE 
            WHEN LAG(t.total_events) OVER (ORDER BY j.week_start) < 50 THEN NULL
            WHEN LAG(t.total_events) OVER (ORDER BY j.week_start) = 0 THEN NULL
            ELSE LEAST(GREATEST(
                ROUND(100 * (t.total_events - LAG(t.total_events) OVER (ORDER BY j.week_start))
                      / NULLIF(LAG(t.total_events) OVER (ORDER BY j.week_start), 0), 2)
            , -500), 500)
        END AS wow_total_events_pct,

        (t.api_events - LAG(t.api_events) OVER (ORDER BY j.week_start))                   AS wow_api_events_change,
        CASE 
            WHEN LAG(t.api_events) OVER (ORDER BY j.week_start) < 10 THEN NULL
            WHEN LAG(t.api_events) OVER (ORDER BY j.week_start) = 0 THEN NULL
            ELSE LEAST(GREATEST(
                ROUND(100 * (t.api_events - LAG(t.api_events) OVER (ORDER BY j.week_start))
                      / NULLIF(LAG(t.api_events) OVER (ORDER BY j.week_start), 0), 2)
            , -500), 500)
        END AS wow_api_events_pct,

        (t.sheets_events - LAG(t.sheets_events) OVER (ORDER BY j.week_start))             AS wow_sheets_events_change,
        CASE 
            WHEN LAG(t.sheets_events) OVER (ORDER BY j.week_start) < 10 THEN NULL
            WHEN LAG(t.sheets_events) OVER (ORDER BY j.week_start) = 0 THEN NULL
            ELSE LEAST(GREATEST(
                ROUND(100 * (t.sheets_events - LAG(t.sheets_events) OVER (ORDER BY j.week_start))
                      / NULLIF(LAG(t.sheets_events) OVER (ORDER BY j.week_start), 0), 2)
            , -500), 500)
        END AS wow_sheets_events_pct,

        (t.terminal_events - LAG(t.terminal_events) OVER (ORDER BY j.week_start))         AS wow_terminal_events_change,
        CASE 
            WHEN LAG(t.terminal_events) OVER (ORDER BY j.week_start) < 10 THEN NULL
            WHEN LAG(t.terminal_events) OVER (ORDER BY j.week_start) = 0 THEN NULL
            ELSE LEAST(GREATEST(
                ROUND(100 * (t.terminal_events - LAG(t.terminal_events) OVER (ORDER BY j.week_start))
                      / NULLIF(LAG(t.terminal_events) OVER (ORDER BY j.week_start), 0), 2)
            , -500), 500)
        END AS wow_terminal_events_pct,

        /* Optional WAU deltas by surface with heuristic caps */
        (t.api_wau - LAG(t.api_wau) OVER (ORDER BY j.week_start))                         AS wow_api_wau_change,
        CASE 
            WHEN LAG(t.api_wau) OVER (ORDER BY j.week_start) < 5 THEN NULL
            WHEN LAG(t.api_wau) OVER (ORDER BY j.week_start) = 0 THEN NULL
            ELSE LEAST(GREATEST(
                ROUND(100 * (t.api_wau - LAG(t.api_wau) OVER (ORDER BY j.week_start))
                      / NULLIF(LAG(t.api_wau) OVER (ORDER BY j.week_start), 0), 2)
            , -500), 500)
        END AS wow_api_wau_pct,

        (t.sheets_wau - LAG(t.sheets_wau) OVER (ORDER BY j.week_start))                   AS wow_sheets_wau_change,
        CASE 
            WHEN LAG(t.sheets_wau) OVER (ORDER BY j.week_start) < 5 THEN NULL
            WHEN LAG(t.sheets_wau) OVER (ORDER BY j.week_start) = 0 THEN NULL
            ELSE LEAST(GREATEST(
                ROUND(100 * (t.sheets_wau - LAG(t.sheets_wau) OVER (ORDER BY j.week_start))
                      / NULLIF(LAG(t.sheets_wau) OVER (ORDER BY j.week_start), 0), 2)
            , -500), 500)
        END AS wow_sheets_wau_pct,

        (t.terminal_wau - LAG(t.terminal_wau) OVER (ORDER BY j.week_start))               AS wow_terminal_wau_change,
        CASE 
            WHEN LAG(t.terminal_wau) OVER (ORDER BY j.week_start) < 5 THEN NULL
            WHEN LAG(t.terminal_wau) OVER (ORDER BY j.week_start) = 0 THEN NULL
            ELSE LEAST(GREATEST(
                ROUND(100 * (t.terminal_wau - LAG(t.terminal_wau) OVER (ORDER BY j.week_start))
                      / NULLIF(LAG(t.terminal_wau) OVER (ORDER BY j.week_start), 0), 2)
            , -500), 500)
        END AS wow_terminal_wau_pct
    FROM joined j
    JOIN with_totals t USING (week_start)
    JOIN engagement_analysis ea USING (week_start)
    JOIN cross_surface_analysis csa USING (week_start)
    LEFT JOIN normalized_measures nm USING (week_start)
)

SELECT
    *
FROM with_deltas
WHERE
    week_start <= DATE_TRUNC('week', SYSDATE())
