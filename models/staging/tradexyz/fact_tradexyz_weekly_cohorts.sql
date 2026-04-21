{{
    config(
        materialized="table",
        snowflake_warehouse="TRADEXYZ",
    )
}}

-- Weekly cohort retention for TradeXYZ traders
-- Cohort = the ISO week a wallet first traded on any XYZ market
-- Retention = whether that wallet traded in subsequent weeks (week 0 through week 12)
WITH all_xyz_trades AS (
    SELECT
        from_address
        , DATE_TRUNC('week', trade_timestamp::date) AS activity_week
    FROM {{ ref('fact_hyperliquid_perp_trades') }}
    WHERE base_asset ILIKE 'xyz:%'
)

, first_trade AS (
    SELECT
        from_address
        , MIN(activity_week) AS cohort_week
    FROM all_xyz_trades
    GROUP BY 1
)

, weekly_activity AS (
    SELECT DISTINCT
        from_address
        , activity_week
    FROM all_xyz_trades
)

, cohort_weeks AS (
    SELECT
        f.cohort_week
        , w.activity_week
        , f.from_address
        , DATEDIFF('week', f.cohort_week, w.activity_week) AS week_number
    FROM first_trade AS f
    INNER JOIN weekly_activity AS w
        ON f.from_address = w.from_address
    WHERE DATEDIFF('week', f.cohort_week, w.activity_week) BETWEEN 0 AND 12
)

, cohort_sizes AS (
    SELECT
        cohort_week
        , COUNT(DISTINCT from_address) AS cohort_size
    FROM first_trade
    GROUP BY 1
)

SELECT
    cw.cohort_week
    , cw.week_number
    , cs.cohort_size
    , COUNT(DISTINCT cw.from_address) AS retained_users
    , COUNT(DISTINCT cw.from_address)::float
    / NULLIF(cs.cohort_size, 0) AS retention_rate
FROM cohort_weeks AS cw
INNER JOIN cohort_sizes AS cs
    ON cw.cohort_week = cs.cohort_week
GROUP BY 1, 2, 3
ORDER BY cohort_week, week_number
