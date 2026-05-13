{{
    config(
        materialized='table',
        snowflake_warehouse='LIGHTER',
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

/*
  Lighter perp metrics rolled up by token_type.

  Refactored 2026-05-07 — replaces the inline 200-line CASE classifier
  with a JOIN against the venue-AGNOSTIC `dim_perp_tokens` (asset
  taxonomy shared across all perp venues). Lighter-specific
  normalisation (U-prefix strip) lives in the `lighter_canonical_with_sym`
  CTE; Lighter-specific fallback rules (Forex / Stablecoins regex /
  equity-ticker catch-all) sit immediately after the dim JOIN so seed
  hits win first.

  Behaviour change vs the previous 200-line CASE:
    - 'Lending/Borrowing' label is replaced with 'DeFi' (the canonical
      umbrella; UNI/CRV/SUSHI aren't lending).
    - 'LIT' is now classified as DeFi (Lighter's protocol token), not as
      a Major. Lighter's previous "treat own token as major" was
      venue-bias relative to the canonical asset taxonomy.
    - 'IMX' classifies as L2 (Immutable X is a zk-rollup), not Gaming.
    - HL/Lighter/HIP-3 now share one classification source-of-truth.
*/

WITH oi_data AS (
    SELECT
        cast(date AS date) AS date
        , upper(symbol) AS symbol
        , MAX(oi_notional_value) AS oi_notional_value
    FROM {{ ref('fact_lighter_oi_data') }}
    WHERE date >= '2025-09-08'
    GROUP BY 1, 2
)

, lighter_stats AS (
    SELECT
        cast(date AS date) AS date
        , upper(symbol) AS symbol
        , trade_count
        , volume
    FROM {{ ref('fact_lighter_daily_stats') }}
)

, volume_data AS (
    SELECT
        cast(date AS date) AS date
        , upper(symbol) AS symbol
        , perp_volume AS volume
    FROM {{ ref('fact_lighter_volume') }}
)

, date_spine AS (
    SELECT date
    FROM {{ ref('dim_date_spine') }}
    WHERE date BETWEEN date '2025-01-17' AND (to_date(sysdate()) - 1)
)

, tokens AS (
    SELECT DISTINCT symbol FROM oi_data
    UNION
    SELECT DISTINCT symbol FROM lighter_stats
    UNION
    SELECT DISTINCT symbol FROM volume_data
)

, token_date_spine AS (
    SELECT d.date, t.symbol
    FROM date_spine d
    CROSS JOIN tokens t
)

, combined_data AS (
    SELECT
        tds.date
        , tds.symbol AS token
        , MAX(o.oi_notional_value) * 2 AS open_interest
        , MAX(s.trade_count) AS perp_txns
        , MAX(v.volume) AS perp_volume
    FROM token_date_spine tds
    LEFT JOIN oi_data o ON o.date = tds.date AND o.symbol = tds.symbol
    LEFT JOIN lighter_stats s ON s.date = tds.date AND s.symbol = tds.symbol
    LEFT JOIN volume_data v ON v.date = tds.date AND v.symbol = tds.symbol
    GROUP BY 1, 2
)

/*
  Lighter-specific canonicalisation:
    1. U-prefix strip (UBTC → BTC, etc.)
    2. Trailing 'USD' strip — Lighter emits quote-attached symbols like
       HYUNDAIUSD / SAMSUNGUSD / SKHYNIXUSD / BTCUSD. Strip trailing
       'USD' when the prefix is ≥ 4 chars so we don't break bare 'USD'
       (Forex), 'USDC'/'USDT'/etc. (Stablecoins, end with 'C'/'T' anyway).
       6-letter Forex pairs (EURUSD) become 3-letter base codes (EUR)
       which still classify as Forex via the macro.
*/
, lighter_u_stripped AS (
    SELECT
        cd.*
        , CASE
            WHEN cd.token IN (
                'UBTC', 'UETH', 'USOL', 'UAVAX', 'UBNB', 'UATOM',
                'UDOGE', 'UBONK', 'UMON', 'UPUMP', 'UXPL', 'UFART', 'UENA'
            )
                THEN substr(cd.token, 2)
            ELSE cd.token
        END AS u_stripped
    FROM combined_data cd
)

, lighter_canonical_with_sym AS (
    SELECT
        u.*
        , CASE
            WHEN length(u.u_stripped) > 3
                AND right(u.u_stripped, 3) = 'USD'
                THEN substr(u.u_stripped, 1, length(u.u_stripped) - 3)
            ELSE u.u_stripped
        END AS canonical_sym
    FROM lighter_u_stripped u
)

, lighter_classified AS (
    SELECT
        cs.date
        , cs.open_interest
        , cs.perp_txns
        , cs.perp_volume
        , COALESCE(
            dim.token_type,
            {{ classify_perp_token_fallback('cs.canonical_sym') }}
        ) AS token_type
    FROM lighter_canonical_with_sym cs
    LEFT JOIN {{ ref('dim_perp_tokens') }} dim
        ON dim.symbol = cs.canonical_sym
)

, combined_data_by_token_group AS (
    SELECT
        date
        , token_type
        , SUM(coalesce(open_interest, 0)) AS open_interest
        , SUM(coalesce(perp_txns, 0)) AS perp_txns
        , SUM(coalesce(perp_volume, 0)) AS perp_volume
    FROM lighter_classified
    WHERE open_interest IS NOT NULL
       OR perp_txns IS NOT NULL
       OR perp_volume IS NOT NULL
    GROUP BY date, token_type
)

SELECT
    date
    , token_type
    , open_interest
    , perp_txns
    , perp_volume
FROM combined_data_by_token_group
WHERE open_interest > 0
   OR perp_txns > 0
   OR perp_volume > 0
ORDER BY date, token_type
