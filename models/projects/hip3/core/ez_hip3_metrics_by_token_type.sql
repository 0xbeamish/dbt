{{
    config(
        materialized="table",
        database='RESULTS',
        snowflake_warehouse="HIP3",
        schema='EZ_METRICS_BY_DIMENSION',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

/*
  HIP-3 perp metrics rolled up by token_type.

  Refactored 2026-05-07 — replaces the inline 513-line CASE classifier
  with a JOIN against the venue-AGNOSTIC `dim_perp_tokens` (asset
  taxonomy shared across all perp venues).

  HIP-3-specific notes:
    - Tokens come from `fact_hyperliquid_hip3_metrics.base_asset_clean`,
      already de-namespaced (no `XYZ:` prefix), so canonicalisation is
      just U-prefix strip and uppercase.
    - HIP-3 lists hundreds of single-name equities (NVDA, TSLA, AMZN,
      MSFT, AAPL, BRK, etc.). Rather than enumerate them all in the
      seed, the fallback CASE catches "looks-like-an-equity-ticker"
      via a 1-5-uppercase-letter regex AFTER the seed lookup wins for
      crypto / commodity / etc.

  Behaviour change vs the previous 513-line CASE:
    - 'Crypto Majors' lump replaced with per-major buckets (BTC, ETH,
      SOL, HYPE individually). Per-asset signal preserved.
    - 'Crypto L1' / 'Crypto L2' / 'Crypto AI' / 'Crypto Memecoins' /
      'Crypto Privacy' renamed to canonical 'L1' / 'L2' / 'AI' /
      'Memecoins' / 'Privacy Coin'. Crypto prefix is redundant in this
      context.
    - 'FX' renamed to 'Forex' (industry-standard).
    - 'Chinese Equities' → 'China Stocks' to match HL/Lighter regional
      stock conventions.
    - 'Indices' bucket now splits into 'Indices' (broad markets — SPX /
      NDX / RUT), 'Thematic' (basket themes — MAG7 / SEMIS / DEFENSE /
      BIOTECH / ROBOT / NUCLEAR / INFOTECH / ENERGY) and 'ETFs' (EWJ /
      EWY / KWEB / SEMI / USBOND etc.). Semantic distinction preserved.
    - 'Crypto Perps' bucket dropped (vague catch-all without semantic
      content). LIT/PUMP/etc. now classify via seed (DeFi, Memecoins).
    - GLDMINE moves from 'Commodities' to 'ETFs' (it's a tradable ETF,
      not raw gold).
*/

WITH hip3_metrics AS (
    SELECT
        date
        , provider AS dex
        , base_asset_clean AS token
        , perp_txns
        , perp_dau
        , fees AS perp_fees
        , volume AS perp_volume
        , open_interest
        , funding_rate
    FROM {{ ref('fact_hyperliquid_hip3_metrics') }}
)

, hip3_canonical_with_sym AS (
    SELECT
        m.*
        , CASE
            WHEN upper(m.token) IN (
                'UBTC', 'UETH', 'USOL', 'UAVAX', 'UBNB', 'UATOM',
                'UDOGE', 'UBONK', 'UMON', 'UPUMP', 'UXPL', 'UFART', 'UENA'
            )
                THEN substr(upper(m.token), 2)
            ELSE upper(m.token)
        END AS canonical_sym
    FROM hip3_metrics m
)

, hip3_classified AS (
    SELECT
        cs.date
        , cs.perp_txns
        , cs.perp_dau
        , cs.perp_fees
        , cs.perp_volume
        , cs.open_interest
        , COALESCE(
            dim.token_type,
            {{ classify_perp_token_fallback('cs.canonical_sym') }}
        ) AS token_type
    FROM hip3_canonical_with_sym cs
    LEFT JOIN {{ ref('dim_perp_tokens') }} dim
        ON dim.symbol = cs.canonical_sym
)

, aggregated AS (
    SELECT
        date
        , token_type
        , SUM(perp_txns) AS perp_txns
        , MAX(perp_dau) AS perp_dau
        , SUM(perp_fees) AS perp_fees
        , SUM(perp_volume) AS perp_volume
        , SUM(open_interest) AS open_interest
    FROM hip3_classified
    GROUP BY date, token_type
)

, date_spine AS (
    SELECT
        ds.date
        , tt.token_type
    FROM {{ ref('dim_date_spine') }} AS ds
    CROSS JOIN (SELECT DISTINCT token_type FROM hip3_classified) AS tt
    WHERE
        ds.date >= (SELECT min(date) FROM hip3_metrics)
        AND ds.date < to_date(sysdate())
)

SELECT
    date_spine.date
    , date_spine.token_type
    , aggregated.perp_txns
    , aggregated.perp_dau
    , aggregated.perp_fees
    , aggregated.perp_volume
    , aggregated.open_interest
FROM date_spine
LEFT JOIN aggregated
    ON
        date_spine.date = aggregated.date
        AND date_spine.token_type = aggregated.token_type
ORDER BY date_spine.date, date_spine.token_type
