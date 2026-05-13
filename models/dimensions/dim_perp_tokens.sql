{{
    config(
        materialized="table",
        snowflake_warehouse="COMMON",
        tags=["dimensions", "production"],
    )
}}
{# Lives in the project default schema (PROD in prod target, DEV_<user> in
   dev). Not in HYPERLIQUID.CORE — venue-agnostic dim shouldn't be inside
   any one venue's database; it's referenced by every venue's ez model. #}

/*
  dim_perp_tokens
  ----------------
  Venue-AGNOSTIC token classification. One row per canonical sym (BTC, ETH,
  GOLD, AAPL, ...). The classification is universal across venues — what
  varies per venue is how raw market identifiers (BTC-USD, btc:USDT-PERP,
  XYZ:AAPL, ...) get normalised down to the canonical sym.

  Per-venue normalisation lives in each venue's `ez_<venue>_metrics_by_token_type`
  model (where the venue-specific weirdness already exists). Each ez does:

      normalized AS (
          SELECT cd.*, <venue-specific canonicalisation> AS canonical_sym, ...
          FROM combined_data cd
      )
      SELECT
          ...,
          COALESCE(
              dim.token_type,
              <venue-specific fallback CASE>,
              'Others'
          ) AS token_type
      FROM normalized n
      LEFT JOIN ref('dim_perp_tokens') dim ON dim.symbol = n.canonical_sym
      ...

  This keeps:
    - The ASSET classification universal (one row per asset, not per venue)
    - The VENUE-specific quirks (HL HIP-3 namespace catch-all, dYdX v4
      symbol stripping, etc.) where the rest of the venue's logic lives

  Step 1 ships HL only. Subsequent PRs (Step 4+) onboard Lighter, HIP-3
  standalone, Drift, Apex, dYdX v4 etc. by adding small per-venue
  normalisation + fallback in their own ez models — the seed and dim
  do not change shape.
*/

SELECT
    symbol
    , token_type
    , asset_class
    , reference_asset
    , oracle_source
FROM {{ ref('seed_perp_tokens') }}
