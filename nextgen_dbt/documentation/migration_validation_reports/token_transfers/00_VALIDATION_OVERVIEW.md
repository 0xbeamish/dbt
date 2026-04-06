# Token Transfers Validation Overview

**Last updated:** 2026-04-05
**Total chains:** 26 (25 active + story disabled)
**Total rows:** ~66.6B (token_transfers), ~68B (decoded_events)

## Validation Status

| Chain | Decoded Events | Token Transfers | Legacy Core | Stablecoin Transfers | Stablecoin Volume | Notes |
|-------|---------------|-----------------|-------------|----------------------|-------------------|-------|
| abstract | PASS | PASS | PASS | N/A | N/A | 4.65% priced (new chain) |
| arbitrum | PASS | PASS | PASS | FAIL (amount_native) | WARN (expected) | |
| avalanche | WARN (5 dupes) | PASS | PASS | FAIL (amount_native) | WARN (expected) | 30 date gaps (upstream) |
| base | PASS | PASS | PASS | FAIL (amount_native) | WARN (expected) | |
| berachain | WARN (20-day gap) | PASS | PASS | N/A | N/A | 20-day upstream gap Feb-Mar 2026 |
| bsc | WARN (2 dupes) | WARN (null amounts) | ERROR (no table) | ERROR (auth timeout) | WARN (expected) | 1,502 null amount_raw from EIP-223 |
| celo | PASS | PASS | PASS | FAIL (amount_native) | WARN (expected) | 98.67% priced (best) |
| codex | PASS | PASS | PASS | N/A | N/A | Sparse chain, 233 active days |
| ethereum | WARN (10 dupes) | WARN (46 dupes) | PASS | ERROR (auth timeout) | WARN (expected) | Dupes on 2026-03-30 |
| hyperevm | PASS | PASS | PASS | PASS | WARN (expected) | 14.5% decode failure (Swap UDF) |
| ink | WARN (3 dupes) | **FAIL** | PASS | N/A | N/A | 100.6M historical non-transfer rows |
| kaia | PASS | PASS | PASS | PASS | WARN (expected) | 46.9% priced, only 3 symbols |
| linea | PASS | PASS | PASS | PASS | WARN (expected) | |
| monad | PASS | PASS | PASS | PASS | WARN (expected) | 86 date gaps (upstream testnet) |
| optimism | PASS | PASS | PASS | FAIL (amount_native) | WARN (expected) | |
| plasma | PASS | WARN (0.48% priced) | PASS | FAIL (amount_native) | WARN (expected) | Dominated by unpriced tokens |
| plume | PASS | PASS | PASS | N/A | N/A | High mint/burn (RWA chain) |
| polygon | PASS | WARN (null amounts) | ERROR (no table) | FAIL (amount_native) | WARN (expected) | 12 null amount_raw |
| sei | PASS | PASS | PASS | PASS | WARN (expected) | |
| soneium | PASS | PASS | N/A | N/A | N/A | |
| sonic | PASS | PASS | PASS | PASS | WARN (expected) | 3-day upstream gap Mar 26-28 |
| story | **FAIL** | N/A | N/A | N/A | N/A | 0.007% coverage, upstream stale since 2026-03-13 |
| tempo | PASS | PASS | ERROR (config) | PASS | WARN (expected) | |
| tron | PASS | **FAIL** | PASS | N/A (Base58) | N/A | 11 days stale (max_date 2026-03-25) |
| unichain | PASS | **FAIL** | PASS | N/A | N/A | 188K orphaned rows on 2026-03-24 |
| worldchain | PASS | WARN (3M gap) | N/A | N/A | N/A | 3M extraction gap on 2026-03-24 |
| zksync | PASS | **FAIL** | N/A | N/A | N/A | DEXTF $1.14T decimal error, 19% priced |

## Summary (2026-04-05 Full Re-validation)

Post-detection grain refactor (PR #3601) revalidation + 6-day decoded_events backfill to fill the 2026-04-01 pipeline gap.

### Decoded Events (Phases 1-5)
- **22 PASS, 4 WARN, 1 FAIL**
- 2026-04-01 gap confirmed filled across all 26 active chains
- Zero missing events (decoded vs dim-matchable) on all chains
- Zero orphans, zero hash mismatches across all chains
- Minor duplicates on 4 chains (avalanche 5, bsc 2, ethereum 10, ink 3) — pre-existing
- Story FAIL: 0.007% coverage (9,256 rows), upstream stale since 2026-03-13, no recency watermark
- All watermarks current: synced_through_ts = 2026-04-04 20:04:49

### Token Transfers (Phases 1-5)
- **16 PASS, 6 WARN, 4 FAIL**
- Zero duplicates on 25/26 chains (ethereum has 46 pairs on 2026-03-30)
- Zero orphans (last 3 days) across all chains
- All watermarks current: synced_through_ts = 2026-04-04 20:04:49, last_synced = 2026-04-05 09:16:23
- 4 FAIL chains need targeted cleanup (see Open Items)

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

## Open Items

Tracked in #3607.

1. **ink historical cleanup** — 100.6M non-transfer events (Swap, Approval, etc.) in historical data. Recent data clean. Requires scoped `fully_backfill_chains: ["ink"]` run.
2. **tron 11 days stale** — token_transfers max_date is 2026-03-25. Needs catch-up run with extended lookback.
3. **unichain orphaned rows** — 188K rows on 2026-03-24 in token_transfers with no upstream decoded_events. Needs cleanup or re-backfill.
4. **worldchain extraction gap** — 3M-row gap on 2026-03-24 (3 rows extracted vs 3M upstream). Needs re-process.
5. **zksync DEXTF decimal error** — Token at `0x9929bcac...` has wrong decimal metadata producing $1.14T values. CoinGecko metadata issue. Also only 19% pricing coverage.
6. **ethereum 46 duplicate pairs** — All on 2026-03-30 from overlapping incremental windows. Low priority.
7. **BZR pricing artifact** — Cross-chain CoinGecko low-liquidity pricing issue on avalanche, polygon, optimism, base, arbitrum, linea. Cosmetic.
8. **bsc/polygon legacy token_transfers tables** — Never existed in legacy. Remove tests from schema.yml.
9. **tempo test config** — References `amount_native` not on enriched view.
10. **story upstream stale** — fact_events stopped at 2026-03-13, decoded_events has 9,256 total rows. Upstream ingestion issue.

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

**WARNING:** Never run all legacy comparison tests together in a scheduled build. They are gated behind `var('run_legacy_comparison', false)` and the large chains (ethereum, arbitrum, base) can take 5-8 hours each on `NEXTGEN_EVM_XL`.
