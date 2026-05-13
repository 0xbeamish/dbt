{{
    config(
        materialized="table",
        snowflake_warehouse="OSTIUM",
        database="ostium",
        schema="core",
        alias="ez_metrics_by_token_type",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

/*
  Ostium perp metrics rolled up by token_type.

  Ostium is RWA-pure: commodities (XAU, CL, BRENT, HG), FX (EURUSD,
  USDJPY), indices (NDX, DAX, FTSE, NIK, KR2550, HSI), and single-stock
  equities (NVDA, TSLA, AAPL, MSFT, etc.). A handful of crypto majors
  (BTC, ETH, SOL, HYPE) round it out.

  Source-of-truth note (/dimitry):
    - Mirrors `fact_ostium_metrics` volume semantics: every trade
      contributes TWO fills — open-side notional (collateral × leverage)
      on the open date, close-side notional (latest_leverage ×
      (collateral + collateral_delta)) on the close date. This matches
      industry "executed notional" convention and is the reason the
      published `ez_ostium_metrics.perp_volume` ≈ 2× the opens-only
      volume.
    - Closures don't carry `MARKET_PAIR` in `fact_ostium_trades_closures`
      — we JOIN to opens by `trade_id` to recover the pair, then flatten
      both timestamps into per-fill rows.
    - Symbols come from on-chain `bytes32` strings via `HEX_TO_UTF8` in
      `fact_ostium_market_pairs.from_symbol`, so they carry trailing
      `\0` padding. Strip via `replace(sym, chr(0), '')` + trim.

  Ostium-specific canonicalisation:
    1. Strip null bytes + uppercase.
    2. SPX → SPX500 rewrite. The seed has `SPX,Memecoins,Crypto,,`
       (SPX6900) since HL/Lighter use bare `SPX` for the memecoin.
       Ostium's `SPX` is the S&P 500 index. Rewrite before the dim
       lookup so the index hits the Indices bucket.

  Known upstream issue: `fact_ostium_trades_open` is a non-incremental
  TABLE staging model. As of writing it lags `fact_ostium_metrics` by
  ~13 days. Recent dates in this model will be NULL until the staging
  fact is refreshed by the Dagster pipeline.
*/

WITH market_pairs AS (
    -- One row per (pairs_version, pair_index). V1 and V2 use DIFFERENT
    -- pair_index → symbol mappings, so JOINs must include pairs_version.
    SELECT
        pairs_version
        , pair_index
        , from_symbol
        , to_symbol
    FROM (
        SELECT
            pairs_version
            , pair_index
            , from_symbol
            , to_symbol
            , row_number() OVER (
                PARTITION BY pairs_version, pair_index
                ORDER BY block_timestamp DESC
            ) AS rn
        FROM {{ ref('fact_ostium_market_pairs') }}
    )
    WHERE rn = 1
)

, opens_with_pair AS (
    -- Open side: notional = collateral × leverage; pair from market_pairs.
    SELECT
        cast(o.block_timestamp AS date) AS date
        , o.pairs_version
        , o.trade_id
        , o.trader
        , o.volume AS notional
        , coalesce(o.dev_fee, 0)
            + coalesce(o.oracle_fee, 0)
            + coalesce(o.vault_open_fee, 0) AS fees
        , mp.from_symbol AS base_sym_raw
    FROM {{ ref('fact_ostium_trades_open') }} AS o
    LEFT JOIN market_pairs AS mp
        ON o.pair_index = mp.pair_index
        AND o.pairs_version = mp.pairs_version
)

, closes_with_pair AS (
    -- Close side: notional = latest_leverage × (collateral + collateral_delta).
    -- JOIN to opens to recover pair (closures don't carry MARKET_PAIR).
    -- JOIN by (trade_id, pairs_version) to avoid V1/V2 trade_id collisions.
    SELECT
        cast(c.block_timestamp AS date) AS date
        , o.pairs_version
        , c.trade_id
        , o.trader
        , coalesce(o.latest_leverage, o.leverage)
            * (o.collateral + coalesce(o.collateral_delta, 0)) AS notional
        , coalesce(c.funding_fees, 0)
            + coalesce(c.rollover_fees, 0)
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
        , c.base_sym_clean
        , CASE
            -- Ostium-specific: SPX = S&P 500, not SPX6900.
            WHEN base_sym_clean = 'SPX' THEN 'SPX500'
            ELSE base_sym_clean
        END AS canonical_sym
    FROM canonicalized AS c
)

, classified AS (
    SELECT
        cs.date
        , cs.trade_id
        , cs.pairs_version
        , cs.trader
        , cs.notional
        , cs.fees
        , COALESCE(
            dim.token_type,
            {{ classify_perp_token_fallback('cs.canonical_sym') }}
        ) AS token_type
    FROM canonical_with_sym AS cs
    LEFT JOIN {{ ref('dim_perp_tokens') }} AS dim
        ON dim.symbol = cs.canonical_sym
)

, aggregated AS (
    -- perp_txns counts distinct trades (one trade = one open + one close = 2 rows
    -- in `classified` after UNION). Distinct-on (pairs_version, trade_id) collapses
    -- back to per-trade counts so this aligns with HL/Lighter/HIP-3 semantics.
    -- perp_volume keeps the open+close double-count to match prod ez_ostium_metrics.
    SELECT
        date
        , token_type
        , sum(notional) AS perp_volume
        , count(DISTINCT pairs_version || ':' || trade_id::string) AS perp_txns
        , count(DISTINCT trader) AS perp_dau
        , sum(fees) AS perp_fees
    FROM classified
    WHERE date IS NOT NULL
    GROUP BY date, token_type
)

, date_spine AS (
    SELECT
        ds.date
        , tt.token_type
    FROM {{ ref('dim_date_spine') }} AS ds
    CROSS JOIN (SELECT DISTINCT token_type FROM classified) AS tt
    WHERE
        ds.date >= (SELECT min(date) FROM classified)
        AND ds.date < to_date(sysdate())
)

SELECT
    date_spine.date
    , date_spine.token_type
    , aggregated.perp_volume
    , aggregated.perp_txns
    , aggregated.perp_dau
    , aggregated.perp_fees
FROM date_spine
LEFT JOIN aggregated
    ON
        date_spine.date = aggregated.date
        AND date_spine.token_type = aggregated.token_type
ORDER BY date_spine.date, date_spine.token_type
