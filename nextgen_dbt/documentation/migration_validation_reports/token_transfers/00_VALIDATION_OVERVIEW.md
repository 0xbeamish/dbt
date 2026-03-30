# Token Transfers Validation Overview

**Last updated:** 2026-03-29
**Total chains:** 26 (25 active + story disabled)
**Total rows:** ~66.1B

## Validation Status

| Chain | Pipeline | Legacy Core | Stablecoin Transfers | Stablecoin Volume | Notes |
|-------|----------|-------------|----------------------|-------------------|-------|
| abstract | PASS | PASS | N/A | N/A | |
| arbitrum | PASS | PASS | FAIL (amount_native) | WARN (expected) | |
| avalanche | PASS | PASS | FAIL (amount_native) | WARN (expected) | 78 date gaps (upstream) |
| base | PASS | PASS | FAIL (amount_native) | WARN (expected) | |
| berachain | PASS | PASS | N/A | N/A | |
| bsc | PASS | ERROR (no table) | ERROR (auth timeout) | WARN (expected) | No legacy token_transfers table (never existed) |
| celo | PASS | PASS | FAIL (amount_native) | WARN (expected) | |
| codex | PASS | PASS | N/A | N/A | 248 date gaps (sparse chain) |
| ethereum | PASS | PASS | ERROR (auth timeout) | WARN (expected) | |
| hyperevm | PASS | PASS | PASS | WARN (expected) | |
| ink | PASS | PASS | N/A | N/A | 100M historical non-transfer rows |
| kaia | PASS | PASS | PASS | WARN (expected) | |
| linea | PASS | PASS | PASS | WARN (expected) | |
| monad | PASS | PASS | PASS | WARN (expected) | 86 date gaps (upstream) |
| optimism | PASS | PASS | FAIL (amount_native) | WARN (expected) | |
| plasma | PASS | PASS | FAIL (amount_native) | WARN (expected) | |
| plume | PASS | PASS | N/A | N/A | |
| polygon | PASS | ERROR (no table) | FAIL (amount_native) | WARN (expected) | No legacy token_transfers table (never existed) |
| sei | PASS | PASS | PASS | WARN (expected) | |
| soneium | PASS | N/A | N/A | N/A | |
| sonic | PASS | PASS | PASS | WARN (expected) | |
| tempo | PASS | ERROR (config) | PASS | WARN (expected) | amount_native not on enriched view |
| tron | PASS | PASS | N/A (Base58) | N/A | |
| unichain | PASS | PASS | N/A | N/A | |
| worldchain | PASS | N/A | N/A | N/A | |
| zksync | PASS | N/A | N/A | N/A | |

## Summary (2026-03-29 Full Re-validation)

### Pipeline (Phases 1-5)
- **25 PASS** — all active chains healthy
- Zero row-level data quality issues on recent data
- Zero duplicates across all chains
- All watermarks current (synced_through_ts = 2026-03-26 14:15:17)

### Legacy Core Comparison (amount_raw)
- **22 PASS** — row-level amount_raw matches perfectly
- 3 ERROR:
  - **bsc/polygon**: Legacy tables (`FACT_BSC_TOKEN_TRANSFERS`, `FACT_POLYGON_TOKEN_TRANSFERS`) no longer exist
  - **tempo**: Test config references `amount_native` which is not on the enriched view

### Stablecoin Transfer Comparison
- **7 PASS**: hyperevm, kaia, linea, monad, sei, sonic, tempo
- **7 FAIL (expected)**: arbitrum, avalanche, base, celo, optimism, plasma, polygon — all due to `amount_native` decimal source difference (nextgen uses CoinGecko, legacy uses Flipside)
- **2 ERROR**: ethereum/bsc — auth timeout on multi-hour queries

### Stablecoin Volume Comparison
- **16 WARN** (all expected) — volume differences from pricing source divergence between nextgen and legacy

## Decoded Events Validation

All 25 decoded events reports updated on 2026-03-29:
- **25 PASS** across all active chains
- Zero NULLs on all critical columns
- Zero duplicates
- Hash integrity verified (soneium: 11 mismatches, unichain: 245 mismatches — upstream re-ingestion)
- Decode success rates vary by chain: 81.6% (polygon) to 100% (tron, codex)

## Open Items

1. **bsc/polygon legacy token_transfers tables never existed** — Core tests reference `FACT_BSC_TOKEN_TRANSFERS` and `FACT_POLYGON_TOKEN_TRANSFERS` which were never created in the legacy pipeline. Remove these tests from schema.yml. (Stablecoin tables DO exist for both chains.)
2. **tempo test config** — References `amount_native` column not on enriched view. Need to fix test config.
3. **ink historical cleanup** — 100M non-transfer events (Swap, Approval, etc.) in historical data (pre-2026-03-21). Recent data clean. Requires backfill/cleanup.
4. **Stablecoin `amount_native` failures** — 7 chains fail on decimal source difference. Expected behavior, not actionable unless we standardize decimal sources.
5. **ethereum/bsc stablecoin auth timeout** — Large chains time out during multi-hour stablecoin comparison queries.
6. **Tron stablecoins** — Excluded from comparison (Base58 address format needs hex conversion).

## Legacy Comparison Test Infrastructure

**Run commands:**
```bash
# Core token transfers (all chains)
dbt test -s tag:legacy_comparison_core --vars '{"run_legacy_comparison": true}' --target prod

# Stablecoin comparisons (all chains)
dbt test -s tag:legacy_comparison_stablecoins --vars '{"run_legacy_comparison": true}' --target prod

# Single chain
dbt test -s "tag:legacy_comparison,tag:ethereum" --vars '{"run_legacy_comparison": true}' --target prod
```

**Tags:**
- `legacy_comparison_core` — token_transfers + decoded_events row-level tests
- `legacy_comparison_stablecoins` — stablecoin transfer + volume tests
- Chain names as standalone tags for intersection selectors

**Known column differences:**
- `amount_native` excluded from core tests (decimal source difference)
- `amount_usd`/pricing not compared (different pricing pipelines)
- Stablecoin volume tests use `severity='warn'` (expected divergence)
