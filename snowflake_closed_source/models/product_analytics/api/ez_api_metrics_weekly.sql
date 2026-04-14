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

-- Single pass over fact table to extract needed columns
WITH base AS (
    SELECT
        DATE_TRUNC('week', event_ts)::DATE            AS week_start,
        LOWER(TRIM(metrics))                    AS metric,
        LOWER(TRIM(symbols))                    AS symbol,
        email
    FROM {{ ref('fact_api_events_gold') }}
    WHERE metrics IS NOT NULL
      AND symbols IS NOT NULL
    {% if is_incremental() %}
    AND DATE_TRUNC('week', event_ts)::DATE >= (
        SELECT COALESCE(MAX(week_start), '1970-01-01'::DATE)
        FROM {{ this }}
    )
    {% endif %}
),

-- Weekly aggregations
weekly_counts AS (
    SELECT
        week_start,
        metric,
        symbol,
        COUNT(*) AS query_count
    FROM base
    GROUP BY week_start, metric, symbol
),
weekly_users AS (
    SELECT
        week_start,
        COUNT(DISTINCT email) AS unique_users
    FROM base
    GROUP BY week_start
),

-- Weekly distinct users per metric and per symbol
users_by_metric AS (
    SELECT
        week_start,
        metric,
        COUNT(DISTINCT email) AS unique_users
    FROM base
    GROUP BY week_start, metric
),
users_by_symbol AS (
    SELECT
        week_start,
        symbol,
        COUNT(DISTINCT email) AS unique_users
    FROM base
    GROUP BY week_start, symbol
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

-- Top 10 metrics
metric_totals AS (
    SELECT week_start, metric, SUM(query_count) AS query_count
    FROM weekly_counts
    GROUP BY week_start, metric
),
metric_rank AS (
    SELECT *,
           DENSE_RANK() OVER (PARTITION BY week_start
                              ORDER BY query_count DESC) AS rnk
    FROM metric_totals
),
top10_metrics AS (
    SELECT * FROM metric_rank WHERE rnk <= 10
),

-- Top 10 symbols
symbol_totals AS (
    SELECT week_start, symbol, SUM(query_count) AS query_count
    FROM weekly_counts
    GROUP BY week_start, symbol
),
symbol_rank AS (
    SELECT *,
           DENSE_RANK() OVER (PARTITION BY week_start
                              ORDER BY query_count DESC) AS rnk
    FROM symbol_totals
),
top10_symbols AS (
    SELECT * FROM symbol_rank WHERE rnk <= 10
),

-- Trending metrics (percentage and absolute uptick)
metric_deltas AS (
    SELECT
        week_start,
        metric,
        query_count,
        LAG(query_count) OVER (PARTITION BY metric ORDER BY week_start)
            AS prev_week_count
    FROM metric_totals
),
metric_trending AS (
    SELECT
        week_start,
        metric,
        prev_week_count,
        query_count                               AS current_week_count,
        query_count - prev_week_count             AS uptick,
        ROUND(
            100 * (query_count - prev_week_count)
            / NULLIF(prev_week_count, 0), 2)      AS pct_inc,
        ROW_NUMBER() OVER (PARTITION BY week_start
                           ORDER BY pct_inc DESC)  AS pct_rank,
        ROW_NUMBER() OVER (PARTITION BY week_start
                           ORDER BY uptick  DESC)  AS abs_rank
    FROM metric_deltas
    WHERE prev_week_count > 0
      AND query_count    > prev_week_count
),
top10_trending_metrics_pct AS (
    SELECT * FROM metric_trending WHERE pct_rank <= 10
),
top10_trending_metrics_abs AS (
    SELECT * FROM metric_trending WHERE abs_rank <= 10
),

-- Trending symbols (percentage and absolute uptick)
symbol_deltas AS (
    SELECT
        week_start,
        symbol,
        query_count,
        LAG(query_count) OVER (PARTITION BY symbol ORDER BY week_start)
            AS prev_week_count
    FROM symbol_totals
),
symbol_trending AS (
    SELECT
        week_start,
        symbol,
        prev_week_count,
        query_count                               AS current_week_count,
        query_count - prev_week_count             AS uptick,
        ROUND(
            100 * (query_count - prev_week_count)
            / NULLIF(prev_week_count, 0), 2)      AS pct_inc,
        ROW_NUMBER() OVER (PARTITION BY week_start
                           ORDER BY pct_inc DESC)  AS pct_rank,
        ROW_NUMBER() OVER (PARTITION BY week_start
                           ORDER BY uptick  DESC)  AS abs_rank
    FROM symbol_deltas
    WHERE prev_week_count > 0
      AND query_count    > prev_week_count
),
top10_trending_pct AS (
    SELECT * FROM symbol_trending WHERE pct_rank <= 10
),
top10_trending_abs AS (
    SELECT * FROM symbol_trending WHERE abs_rank <= 10
),

-- JSON aggregations
metrics_json AS (
    SELECT
        week_start,
        OBJECT_AGG(
            metric,
            OBJECT_CONSTRUCT('query_count', query_count)
        ) AS top10_metrics_json
    FROM top10_metrics
    GROUP BY week_start
),
symbols_json AS (
    SELECT
        week_start,
        OBJECT_AGG(
            symbol,
            OBJECT_CONSTRUCT('query_count', query_count)
        ) AS top10_symbols_json
    FROM top10_symbols
    GROUP BY week_start
),
users_per_metric_json AS (
    SELECT
        week_start,
        OBJECT_AGG(metric, unique_users) AS users_per_metric_json
    FROM users_by_metric
    GROUP BY week_start
),
users_per_symbol_json AS (
    SELECT
        week_start,
        OBJECT_AGG(symbol, unique_users) AS users_per_symbol_json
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
trending_metrics_pct_json AS (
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
    FROM top10_trending_metrics_pct
    GROUP BY week_start
),
trending_metrics_abs_json AS (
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
    FROM top10_trending_metrics_abs
    GROUP BY week_start
),
trending_pct_json AS (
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
    FROM top10_trending_pct
    GROUP BY week_start
),
trending_abs_json AS (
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
    FROM top10_trending_abs
    GROUP BY week_start
),

-- Final weekly summary
weekly_summary AS (
    SELECT
        week_start,
        SUM(query_count) AS event_count
    FROM weekly_counts
    GROUP BY week_start
)

SELECT
    ws.week_start,
    ws.event_count,
    wu.unique_users                                         AS wau,
    COALESCE(m.top10_metrics_json,   OBJECT_CONSTRUCT()) AS top10_metrics_json,
    COALESCE(s.top10_symbols_json,   OBJECT_CONSTRUCT()) AS top10_symbols_json,
    COALESCE(upm.users_per_metric_json, OBJECT_CONSTRUCT()) AS users_per_metric_json,
    COALESCE(ups.users_per_symbol_json, OBJECT_CONSTRUCT()) AS users_per_symbol_json,
    COALESCE(upmc.users_per_metric_changes_json, OBJECT_CONSTRUCT()) AS users_per_metric_changes_json,
    COALESCE(upsc.users_per_symbol_changes_json, OBJECT_CONSTRUCT()) AS users_per_symbol_changes_json,
    COALESCE(tmp.top10_trending_metrics_json, OBJECT_CONSTRUCT()) AS top10_trending_metrics_json,
    COALESCE(tma.top10_absolute_trending_metrics_json, OBJECT_CONSTRUCT()) AS top10_absolute_trending_metrics_json,
    COALESCE(tp.top10_trending_symbols_json, OBJECT_CONSTRUCT()) AS top10_trending_symbols_json,
    COALESCE(ta.top10_absolute_trending_symbols_json, OBJECT_CONSTRUCT()) AS top10_absolute_trending_symbols_json
FROM weekly_summary          ws
LEFT JOIN weekly_users       wu ON ws.week_start = wu.week_start
LEFT JOIN metrics_json       m  ON ws.week_start = m.week_start
LEFT JOIN symbols_json       s  ON ws.week_start = s.week_start
LEFT JOIN users_per_metric_json upm ON ws.week_start = upm.week_start
LEFT JOIN users_per_symbol_json ups ON ws.week_start = ups.week_start
LEFT JOIN users_per_metric_changes_json upmc ON ws.week_start = upmc.week_start
LEFT JOIN users_per_symbol_changes_json upsc ON ws.week_start = upsc.week_start
LEFT JOIN trending_metrics_pct_json tmp ON ws.week_start = tmp.week_start
LEFT JOIN trending_metrics_abs_json tma ON ws.week_start = tma.week_start
LEFT JOIN trending_pct_json  tp ON ws.week_start = tp.week_start
LEFT JOIN trending_abs_json  ta ON ws.week_start = ta.week_start
ORDER BY ws.week_start
