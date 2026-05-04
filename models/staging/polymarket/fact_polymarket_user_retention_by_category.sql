{{
    config(
        materialized="table",
        snowflake_warehouse="POLYMARKET"
    )
}}

-- Rolling active-user cohorts per category.
-- Cohort = (month, category) = users who traded that category that month.
-- retention_N = % of that cohort active in the SAME category N months later.
-- A user trading multiple categories contributes to one cohort per category.

WITH user_monthly_activity AS (
    SELECT DISTINCT
        DATE_TRUNC('month', CAST(trade_timestamp AS DATE)) AS activity_month,
        LOWER(maker_address) AS maker_address,
        COALESCE(category, 'Uncategorized') AS category
    FROM {{ ref("fact_polymarket_trades") }}
    WHERE maker_address IS NOT NULL
      AND trade_timestamp IS NOT NULL
      AND CAST(trade_timestamp AS DATE) < DATE_TRUNC('month', CURRENT_DATE())
),

cohort_sizes AS (
    SELECT
        activity_month AS cohort_month,
        category,
        COUNT(DISTINCT maker_address) AS cohort_size
    FROM user_monthly_activity
    GROUP BY 1, 2
),

-- Self-join is bounded at 12 months to keep this O(users × 12) instead of
-- O(users × months²). Frontend only renders 12 cohort columns.
cross_month_activity AS (
    SELECT
        a.maker_address,
        a.category,
        a.activity_month AS cohort_month,
        DATEDIFF('month', a.activity_month, b.activity_month) AS period_number
    FROM user_monthly_activity a
    INNER JOIN user_monthly_activity b
        ON a.maker_address = b.maker_address
        AND a.category = b.category
        AND b.activity_month >= a.activity_month
        AND b.activity_month <= DATEADD('month', 12, a.activity_month)
),

retention AS (
    SELECT
        cohort_month,
        category,
        period_number,
        COUNT(DISTINCT maker_address) AS retained_users
    FROM cross_month_activity
    GROUP BY 1, 2, 3
)

SELECT
    r.cohort_month,
    r.category,
    cs.cohort_size,
    r.period_number,
    r.retained_users,
    ROUND(r.retained_users / NULLIF(cs.cohort_size, 0), 4) AS retention_pct
FROM retention r
INNER JOIN cohort_sizes cs
    ON r.cohort_month = cs.cohort_month
    AND r.category = cs.category
