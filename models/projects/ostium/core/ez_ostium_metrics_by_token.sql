{{
    config(
        materialized="table",
        snowflake_warehouse="OSTIUM",
        database="ostium",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

/*
  Ostium perp metrics rolled up by token (canonical symbol).

  Same source-of-truth as ez_ostium_metrics_by_token_type, but groups by
  the canonical symbol rather than the token_type bucket. Useful for
  per-asset drilldowns (e.g., XAU, BTC, NVDA, EUR/USD).

  Volume semantics: mirrors fact_ostium_metrics' open+close double-count
  (every trade contributes two fills, matching industry "executed
  notional" convention).
*/

WITH market_pairs AS (
    SELECT pairs_version, pair_index, from_symbol, to_symbol
    FROM (
        SELECT
            pairs_version, pair_index, from_symbol, to_symbol,
            row_number() OVER (
                PARTITION BY pairs_version, pair_index
                ORDER BY block_timestamp DESC
            ) AS rn
        FROM {{ ref('fact_ostium_market_pairs') }}
    )
    WHERE rn = 1
)

, opens_with_pair AS (
    SELECT
        cast(o.block_timestamp AS date) AS date
        , o.pairs_version
        , o.trade_id
        , o.trader
        , o.volume AS notional
        , coalesce(o.dev_fee, 0) + coalesce(o.oracle_fee, 0)
            + coalesce(o.vault_open_fee, 0) AS fees
        , mp.from_symbol AS base_sym_raw
    FROM {{ ref('fact_ostium_trades_open') }} AS o
    LEFT JOIN market_pairs AS mp
        ON o.pair_index = mp.pair_index
        AND o.pairs_version = mp.pairs_version
)

, closes_with_pair AS (
    SELECT
        cast(c.block_timestamp AS date) AS date
        , o.pairs_version
        , c.trade_id
        , o.trader
        , coalesce(o.latest_leverage, o.leverage)
            * (o.collateral + coalesce(o.collateral_delta, 0)) AS notional
        , coalesce(c.funding_fees, 0) + coalesce(c.rollover_fees, 0)
            + coalesce(c.vault_liq_fees, 0) AS fees
        , mp.from_symbol AS base_sym_raw
    FROM {{ ref('fact_ostium_trades_closures') }} AS c
    INNER JOIN {{ ref('fact_ostium_trades_open') }} AS o
        ON c.trade_id = o.trade_id
        AND c.pairs_version = o.pairs_version
    LEFT JOIN market_pairs AS mp
        ON o.pair_index = mp.pair_index
        AND o.pairs_version = mp.pairs_version
)

, all_fills AS (
    SELECT * FROM opens_with_pair
    UNION ALL
    SELECT * FROM closes_with_pair
)

, canonicalized AS (
    SELECT
        date
        , pairs_version
        , trade_id
        , trader
        , notional
        , fees
        , trim(replace(upper(base_sym_raw), chr(0), '')) AS base_sym_clean
    FROM all_fills
)

, canonical_with_sym AS (
    SELECT
        c.date
        , c.pairs_version
        , c.trade_id
        , c.trader
        , c.notional
        , c.fees
        , CASE
            -- Ostium-specific: SPX = S&P 500, not SPX6900 memecoin.
            WHEN base_sym_clean = 'SPX' THEN 'SPX500'
            ELSE base_sym_clean
        END AS token
    FROM canonicalized AS c
    WHERE base_sym_clean IS NOT NULL AND base_sym_clean != ''
)

, aggregated AS (
    SELECT
        date
        , token
        , sum(notional) AS perp_volume
        , count(DISTINCT pairs_version || ':' || trade_id::string) AS perp_txns
        , count(DISTINCT trader) AS perp_dau
        , sum(fees) AS perp_fees
    FROM canonical_with_sym
    WHERE date IS NOT NULL
    GROUP BY date, token
)

, date_spine AS (
    SELECT ds.date, tt.token
    FROM {{ ref('dim_date_spine') }} AS ds
    CROSS JOIN (SELECT DISTINCT token FROM canonical_with_sym) AS tt
    WHERE
        ds.date >= (SELECT min(date) FROM canonical_with_sym)
        AND ds.date < to_date(sysdate())
)

SELECT
    date_spine.date
    , date_spine.token
    , aggregated.perp_volume
    , aggregated.perp_txns
    , aggregated.perp_dau
    , aggregated.perp_fees
FROM date_spine
LEFT JOIN aggregated
    ON date_spine.date = aggregated.date
    AND date_spine.token = aggregated.token
ORDER BY date_spine.date, date_spine.token
