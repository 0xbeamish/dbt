{{ config(
    materialized='incremental',
    unique_key=['week_start'],
    incremental_strategy='merge',
    cluster_by=['week_start'],
    tags=['product_analytics'],
    snowflake_warehouse='PRODUCT_ANALYTICS',
    database='PRODUCT_ANALYTICS',
    schema='CORE'
) }}

/* 
Weekly analytics for EZ Sheets with top 10 metrics, symbols, trending symbols by % uptick, and trending symbols by absolute uptick
Optimized for performance and maintainability
*/

WITH base_weekly_data AS (
    -- Single scan of fact table to get all weekly aggregations
    SELECT
        DATE_TRUNC('week', event_date)::DATE AS week_start,
        TRIM(metric) AS metric,
        TRIM(symbol) AS symbol,
        COUNT(*) AS event_count,
        SUM(query_count) AS total_query_count
    FROM {{ ref('fact_sheets_events') }}
    WHERE metric IS NOT NULL AND symbol IS NOT NULL
    {% if is_incremental() %}
    -- Only process new data since last run
    AND DATE_TRUNC('week', event_date)::DATE >= (
        SELECT COALESCE(MAX(week_start), '1970-01-01'::DATE)
        FROM {{ this }}
    )
    {% endif %}
    GROUP BY week_start, TRIM(metric), TRIM(symbol)
),

weekly_user_counts AS (
    -- Separate CTE for user counts
    SELECT
        DATE_TRUNC('week', event_date)::DATE AS week_start,
        COUNT(DISTINCT USER_ID) AS unique_users
    FROM {{ ref('fact_sheets_events') }}
    {% if is_incremental() %}
    -- Only process new data since last run
    WHERE DATE_TRUNC('week', event_date)::DATE >= (
        SELECT COALESCE(MAX(week_start), '1970-01-01'::DATE)
        FROM {{ this }}
    )
    {% endif %}
    GROUP BY week_start
),

-- Weekly distinct users per metric and per symbol
users_by_metric AS (
    SELECT
        DATE_TRUNC('week', event_date)::DATE AS week_start,
        LOWER(TRIM(metric)) AS metric,
        COUNT(DISTINCT USER_ID) AS unique_users
    FROM {{ ref('fact_sheets_events') }}
    WHERE metric IS NOT NULL AND TRIM(metric) != ''
    {% if is_incremental() %}
    AND DATE_TRUNC('week', event_date)::DATE >= (
        SELECT COALESCE(MAX(week_start), '1970-01-01'::DATE)
        FROM {{ this }}
    )
    {% endif %}
    GROUP BY week_start, LOWER(TRIM(metric))
),
users_by_symbol AS (
    SELECT
        DATE_TRUNC('week', event_date)::DATE AS week_start,
        LOWER(TRIM(symbol)) AS symbol,
        COUNT(DISTINCT USER_ID) AS unique_users
    FROM {{ ref('fact_sheets_events') }}
    WHERE symbol IS NOT NULL AND TRIM(symbol) != ''
    {% if is_incremental() %}
    AND DATE_TRUNC('week', event_date)::DATE >= (
        SELECT COALESCE(MAX(week_start), '1970-01-01'::DATE)
        FROM {{ this }}
    )
    {% endif %}
    GROUP BY week_start, LOWER(TRIM(symbol))
),

-- Significant changes in distinct users per metric and per symbol
metric_user_deltas AS (
    SELECT
        week_start,
        metric,
        unique_users,
        LAG(unique_users) OVER (PARTITION BY metric ORDER BY week_start) AS prev_users
    FROM users_by_metric
),
metric_user_changes AS (
    SELECT
        week_start,
        metric,
        prev_users,
        unique_users AS current_users,
        (unique_users - prev_users) AS delta,
        ROUND(100.0 * (unique_users - prev_users) / NULLIF(prev_users, 0), 2) AS pct_change
    FROM metric_user_deltas
    WHERE prev_users >= 5
      AND ABS(unique_users - prev_users) >= 15
      AND ABS(ROUND(100.0 * (unique_users - prev_users) / NULLIF(prev_users, 0), 2)) >= 20
),
ranked_metric_user_changes AS (
    SELECT
        week_start,
        metric,
        prev_users,
        current_users,
        delta,
        pct_change,
        ROW_NUMBER() OVER (
            PARTITION BY week_start
            ORDER BY ABS(pct_change) DESC, ABS(delta) DESC
        ) AS rnk
    FROM metric_user_changes
),
top10_metric_user_changes AS (
    SELECT * FROM ranked_metric_user_changes WHERE rnk <= 10
),

symbol_user_deltas AS (
    SELECT
        week_start,
        symbol,
        unique_users,
        LAG(unique_users) OVER (PARTITION BY symbol ORDER BY week_start) AS prev_users
    FROM users_by_symbol
),
symbol_user_changes AS (
    SELECT
        week_start,
        symbol,
        prev_users,
        unique_users AS current_users,
        (unique_users - prev_users) AS delta,
        ROUND(100.0 * (unique_users - prev_users) / NULLIF(prev_users, 0), 2) AS pct_change
    FROM symbol_user_deltas
    WHERE prev_users >= 5
      AND ABS(unique_users - prev_users) >= 15
      AND ABS(ROUND(100.0 * (unique_users - prev_users) / NULLIF(prev_users, 0), 2)) >= 20
),
ranked_symbol_user_changes AS (
    SELECT
        week_start,
        symbol,
        prev_users,
        current_users,
        delta,
        pct_change,
        ROW_NUMBER() OVER (
            PARTITION BY week_start
            ORDER BY ABS(pct_change) DESC, ABS(delta) DESC
        ) AS rnk
    FROM symbol_user_changes
),
top10_symbol_user_changes AS (
    SELECT * FROM ranked_symbol_user_changes WHERE rnk <= 10
),

-- Top 10 metrics calculation
weekly_metrics AS (
    SELECT
        week_start,
        LOWER(TRIM(metric)) AS metric,
        SUM(total_query_count) AS query_count
    FROM base_weekly_data
    WHERE metric IS NOT NULL AND TRIM(metric) != ''
    GROUP BY week_start, LOWER(TRIM(metric))
),

ranked_metrics AS (
    SELECT
        week_start,
        metric,
        query_count,
        DENSE_RANK() OVER (
            PARTITION BY week_start 
            ORDER BY query_count DESC
        ) AS rank
    FROM weekly_metrics
),

top10_metrics AS (
    SELECT
        week_start,
        metric,
        query_count,
        SUM(query_count) OVER (PARTITION BY week_start) AS total_top10_queries
    FROM ranked_metrics
    WHERE rank <= 10
),

-- Top 10 trending metrics by percentage uptick
weekly_metric_totals AS (
    SELECT
        week_start,
        LOWER(TRIM(metric)) AS metric,
        SUM(total_query_count) AS query_count
    FROM base_weekly_data
    WHERE metric IS NOT NULL AND TRIM(metric) != ''
    GROUP BY week_start, LOWER(TRIM(metric))
),

metric_deltas AS (
    SELECT
        week_start,
        metric,
        query_count,
        LAG(query_count) OVER (
            PARTITION BY metric ORDER BY week_start
        ) AS prev_week_count
    FROM weekly_metric_totals
),

metric_pct_change AS (
    SELECT
        week_start,
        metric,
        query_count,
        prev_week_count,
        query_count - COALESCE(prev_week_count, 0) AS uptick,
        ROUND(
            100.0 * (query_count - prev_week_count)
            / NULLIF(prev_week_count, 0), 2
        ) AS pct_inc
    FROM metric_deltas
    WHERE prev_week_count > 0
      AND query_count > prev_week_count
),

ranked_trending_metrics AS (
    SELECT
        week_start,
        metric,
        prev_week_count,
        query_count AS current_week_count,
        uptick,
        pct_inc,
        ROW_NUMBER() OVER (
            PARTITION BY week_start
            ORDER BY pct_inc DESC
        ) AS rank
    FROM metric_pct_change
),

top10_trending_metrics AS (
    SELECT
        week_start,
        metric,
        prev_week_count,
        current_week_count,
        uptick,
        pct_inc
    FROM ranked_trending_metrics
    WHERE rank <= 10
),

-- Top 10 trending metrics by absolute uptick
metric_absolute_deltas AS (
    SELECT
        week_start,
        metric,
        query_count,
        COALESCE(
            LAG(query_count) OVER (
                PARTITION BY metric ORDER BY week_start
            ), 0
        ) AS prev_week_count,
        query_count
        - COALESCE(
              LAG(query_count) OVER (
                  PARTITION BY metric ORDER BY week_start
              ), 0
          ) AS uptick
    FROM weekly_metric_totals
),

ranked_absolute_metrics AS (
    SELECT
        week_start,
        metric,
        prev_week_count,
        query_count AS current_week_count,
        uptick,
        ROW_NUMBER() OVER (
            PARTITION BY week_start
            ORDER BY uptick DESC
        ) AS rank
    FROM metric_absolute_deltas
    WHERE uptick > 0
),

top10_absolute_metrics AS (
    SELECT
        week_start,
        metric,
        prev_week_count,
        current_week_count,
        uptick
    FROM ranked_absolute_metrics
    WHERE rank <= 10
),

-- Top 10 symbols calculation
weekly_symbols AS (
    SELECT
        week_start,
        LOWER(TRIM(symbol)) AS symbol,
        SUM(total_query_count) AS query_count
    FROM base_weekly_data
    WHERE symbol IS NOT NULL AND TRIM(symbol) != ''
    GROUP BY week_start, LOWER(TRIM(symbol))
),

ranked_symbols AS (
    SELECT
        week_start,
        symbol,
        query_count,
        ROW_NUMBER() OVER (
            PARTITION BY week_start 
            ORDER BY query_count DESC
        ) AS rank
    FROM weekly_symbols
),

top10_symbols AS (
    SELECT
        week_start,
        symbol,
        query_count,
        SUM(query_count) OVER (PARTITION BY week_start) AS total_top10_symbols
    FROM ranked_symbols
    WHERE rank <= 10
),

-- Top 10 trending symbols by percentage uptick
weekly_symbol_totals AS (
    SELECT
        week_start,
        LOWER(TRIM(symbol)) AS symbol,
        SUM(total_query_count) AS query_count
    FROM base_weekly_data
    WHERE symbol IS NOT NULL AND TRIM(symbol) != ''
    GROUP BY week_start, LOWER(TRIM(symbol))
),

symbol_deltas AS (
    SELECT
        week_start,
        symbol,
        query_count,
        LAG(query_count) OVER (
            PARTITION BY symbol ORDER BY week_start
        ) AS prev_week_count
    FROM weekly_symbol_totals
),

symbol_pct_change AS (
    SELECT
        week_start,
        symbol,
        query_count,
        prev_week_count,
        query_count - COALESCE(prev_week_count, 0) AS uptick,
        ROUND(
            100.0 * (query_count - prev_week_count)
            / NULLIF(prev_week_count, 0), 2
        ) AS pct_inc
    FROM symbol_deltas
    WHERE prev_week_count > 0
      AND query_count > prev_week_count
),

ranked_trending AS (
    SELECT
        week_start,
        symbol,
        prev_week_count,
        query_count AS current_week_count,
        uptick,
        pct_inc,
        ROW_NUMBER() OVER (
            PARTITION BY week_start
            ORDER BY pct_inc DESC
        ) AS rank
    FROM symbol_pct_change
),

top10_trending AS (
    SELECT
        week_start,
        symbol,
        prev_week_count,
        current_week_count,
        uptick,
        pct_inc
    FROM ranked_trending
    WHERE rank <= 10
),

-- Top 10 trending symbols by absolute uptick
symbol_absolute_deltas AS (
    SELECT
        week_start,
        symbol,
        query_count,
        COALESCE(
            LAG(query_count) OVER (
                PARTITION BY symbol ORDER BY week_start
            ), 0
        ) AS prev_week_count,
        query_count
        - COALESCE(
              LAG(query_count) OVER (
                  PARTITION BY symbol ORDER BY week_start
              ), 0
          ) AS uptick
    FROM weekly_symbol_totals
),

ranked_absolute AS (
    SELECT
        week_start,
        symbol,
        prev_week_count,
        query_count AS current_week_count,
        uptick,
        ROW_NUMBER() OVER (
            PARTITION BY week_start
            ORDER BY uptick DESC
        ) AS rank
    FROM symbol_absolute_deltas
    WHERE uptick > 0
),

top10_absolute AS (
    SELECT
        week_start,
        symbol,
        prev_week_count,
        current_week_count,
        uptick
    FROM ranked_absolute
    WHERE rank <= 10
),

-- JSON aggregation for metrics
metrics_json AS (
    SELECT
        week_start,
        OBJECT_AGG(
            metric,
            OBJECT_CONSTRUCT(
                'query_count', query_count,
                'pct_of_top10', ROUND(100 * query_count / total_top10_queries, 2)
            )
        ) AS top10_metrics_json
    FROM top10_metrics
    GROUP BY week_start
),

-- JSON aggregation for symbols
symbols_json AS (
    SELECT
        week_start,
        OBJECT_AGG(
            symbol,
            OBJECT_CONSTRUCT(
                'query_count', query_count,
                'pct_of_top10', ROUND(100.0 * query_count / total_top10_symbols, 2)
            )
        ) AS top10_symbols_json
    FROM top10_symbols
    GROUP BY week_start
),
users_per_metric_json AS (
    SELECT
        week_start,
        OBJECT_AGG(
            metric,
            unique_users
        ) AS users_per_metric_json
    FROM users_by_metric
    GROUP BY week_start
),
users_per_symbol_json AS (
    SELECT
        week_start,
        OBJECT_AGG(
            symbol,
            unique_users
        ) AS users_per_symbol_json
    FROM users_by_symbol
    GROUP BY week_start
),

users_per_metric_changes_json AS (
    SELECT
        week_start,
        OBJECT_AGG(
            metric,
            OBJECT_CONSTRUCT(
                'prev_users', prev_users,
                'current_users', current_users,
                'delta', delta,
                'pct_change', pct_change
            )
        ) AS users_per_metric_changes_json
    FROM top10_metric_user_changes
    GROUP BY week_start
),
users_per_symbol_changes_json AS (
    SELECT
        week_start,
        OBJECT_AGG(
            symbol,
            OBJECT_CONSTRUCT(
                'prev_users', prev_users,
                'current_users', current_users,
                'delta', delta,
                'pct_change', pct_change
            )
        ) AS users_per_symbol_changes_json
    FROM top10_symbol_user_changes
    GROUP BY week_start
),

-- JSON aggregation for trending symbols (percentage)
trending_json AS (
    SELECT
        week_start,
        OBJECT_AGG(
            symbol,
            OBJECT_CONSTRUCT(
                'prev_week_count', prev_week_count,
                'current_week_count', current_week_count,
                'uptick', uptick,
                'pct_increase', pct_inc
            )
        ) AS top10_trending_symbols_json
    FROM top10_trending
    GROUP BY week_start
),

-- JSON aggregation for trending symbols (absolute)
absolute_trending_json AS (
    SELECT
        week_start,
        OBJECT_AGG(
            symbol,
            OBJECT_CONSTRUCT(
                'prev_week_count', prev_week_count,
                'current_week_count', current_week_count,
                'uptick', uptick
            )
        ) AS top10_absolute_trending_symbols_json
    FROM top10_absolute
    GROUP BY week_start
),

-- JSON aggregation for trending metrics (percentage)
trending_metrics_json AS (
    SELECT
        week_start,
        OBJECT_AGG(
            metric,
            OBJECT_CONSTRUCT(
                'prev_week_count', prev_week_count,
                'current_week_count', current_week_count,
                'uptick', uptick,
                'pct_increase', pct_inc
            )
        ) AS top10_trending_metrics_json
    FROM top10_trending_metrics
    GROUP BY week_start
),

-- JSON aggregation for trending metrics (absolute)
absolute_trending_metrics_json AS (
    SELECT
        week_start,
        OBJECT_AGG(
            metric,
            OBJECT_CONSTRUCT(
                'prev_week_count', prev_week_count,
                'current_week_count', current_week_count,
                'uptick', uptick
            )
        ) AS top10_absolute_trending_metrics_json
    FROM top10_absolute_metrics
    GROUP BY week_start
),

-- Weekly summary with all metrics
weekly_summary AS (
    SELECT
        w.week_start,
        SUM(w.total_query_count) AS event_count,  -- Use total_query_count instead of event_count for proper aggregation
        u.unique_users
    FROM base_weekly_data w
    LEFT JOIN weekly_user_counts u ON w.week_start = u.week_start
    GROUP BY w.week_start, u.unique_users
)

-- Final output
SELECT
    w.week_start,
    w.event_count,
    w.unique_users,
    COALESCE(m.top10_metrics_json, OBJECT_CONSTRUCT()) AS top10_metrics_json,
    COALESCE(s.top10_symbols_json, OBJECT_CONSTRUCT()) AS top10_symbols_json,
    COALESCE(upm.users_per_metric_json, OBJECT_CONSTRUCT()) AS users_per_metric_json,
    COALESCE(ups.users_per_symbol_json, OBJECT_CONSTRUCT()) AS users_per_symbol_json,
    COALESCE(upmc.users_per_metric_changes_json, OBJECT_CONSTRUCT()) AS users_per_metric_changes_json,
    COALESCE(upsc.users_per_symbol_changes_json, OBJECT_CONSTRUCT()) AS users_per_symbol_changes_json,
    COALESCE(tm.top10_trending_metrics_json, OBJECT_CONSTRUCT()) AS top10_trending_metrics_json,
    COALESCE(tma.top10_absolute_trending_metrics_json, OBJECT_CONSTRUCT()) AS top10_absolute_trending_metrics_json,
    COALESCE(t.top10_trending_symbols_json, OBJECT_CONSTRUCT()) AS top10_trending_symbols_json,
    COALESCE(a.top10_absolute_trending_symbols_json, OBJECT_CONSTRUCT()) AS top10_absolute_trending_symbols_json
FROM weekly_summary w
LEFT JOIN metrics_json m ON w.week_start = m.week_start
LEFT JOIN symbols_json s ON w.week_start = s.week_start
LEFT JOIN users_per_metric_json upm ON w.week_start = upm.week_start
LEFT JOIN users_per_symbol_json ups ON w.week_start = ups.week_start
LEFT JOIN users_per_metric_changes_json upmc ON w.week_start = upmc.week_start
LEFT JOIN users_per_symbol_changes_json upsc ON w.week_start = upsc.week_start
LEFT JOIN trending_metrics_json tm ON w.week_start = tm.week_start
LEFT JOIN absolute_trending_metrics_json tma ON w.week_start = tma.week_start
LEFT JOIN trending_json t ON w.week_start = t.week_start
LEFT JOIN absolute_trending_json a ON w.week_start = a.week_start
ORDER BY w.week_start
