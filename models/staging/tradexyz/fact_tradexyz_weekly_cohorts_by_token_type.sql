{{
    config(
        materialized="table",
        snowflake_warehouse="TRADEXYZ",
    )
}}

-- Per-token-type weekly cohort retention for TradeXYZ traders.
-- Mirrors fact_polymarket_user_retention_by_category (same shape) and
-- fact_hyperliquid_hip3_metrics_by_token_type (same dimension naming).
--
-- Cohort = (cohort_week, token_type) = wallets whose FIRST trade in that
-- token_type happened in that week. retention_N = % of those wallets that
-- traded any symbol in the same token_type N weeks later (0 ≤ N ≤ 12).
--
-- token_type sources from fact_tradexyz_market_classification.asset_class.
-- The local column was already named asset_class for tradexyz-internal
-- consistency; aliased to token_type here to match the canonical HIP-3
-- dimension name and keep the data-svc handler signature aligned with
-- /prediction-markets/polymarket-retention/ and any future generic
-- by-dimension retention endpoint.

WITH classified_trades AS (
    SELECT
        t.from_address,
        DATE_TRUNC('week', t.trade_timestamp::date) AS activity_week,
        c.asset_class AS token_type
    FROM {{ ref('fact_hyperliquid_perp_trades') }} AS t
    INNER JOIN {{ ref('fact_tradexyz_market_classification') }} AS c
        ON SPLIT_PART(t.base_asset, ':', 2) = c.symbol
    WHERE t.base_asset ILIKE 'xyz:%'
        AND c.asset_class IN ('Equities', 'Indices', 'Commodities', 'FX', 'Crypto')
)

, first_trade_per_type AS (
    SELECT
        from_address,
        token_type,
        MIN(activity_week) AS cohort_week
    FROM classified_trades
    GROUP BY 1, 2
)

, weekly_activity_per_type AS (
    SELECT DISTINCT
        from_address,
        token_type,
        activity_week
    FROM classified_trades
)

, cohort_types AS (
    SELECT
        f.cohort_week,
        f.token_type,
        f.from_address,
        DATEDIFF('week', f.cohort_week, w.activity_week) AS week_number
    FROM first_trade_per_type AS f
    INNER JOIN weekly_activity_per_type AS w
        ON f.from_address = w.from_address
        AND f.token_type = w.token_type
    WHERE DATEDIFF('week', f.cohort_week, w.activity_week) BETWEEN 0 AND 12
)

, cohort_sizes AS (
    SELECT
        cohort_week,
        token_type,
        COUNT(DISTINCT from_address) AS cohort_size
    FROM first_trade_per_type
    GROUP BY 1, 2
)

SELECT
    ct.cohort_week,
    ct.token_type,
    ct.week_number,
    cs.cohort_size,
    COUNT(DISTINCT ct.from_address) AS retained_users,
    COUNT(DISTINCT ct.from_address)::float
        / NULLIF(cs.cohort_size, 0) AS retention_rate
FROM cohort_types AS ct
INNER JOIN cohort_sizes AS cs
    ON ct.cohort_week = cs.cohort_week
    AND ct.token_type = cs.token_type
GROUP BY 1, 2, 3, 4
ORDER BY cohort_week, token_type, week_number
