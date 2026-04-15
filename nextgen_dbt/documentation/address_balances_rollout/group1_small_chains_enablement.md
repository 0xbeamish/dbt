# Address Balances Enablement: Group 1 (Small Chains)

**Date:** 2026-04-14
**Operator:** Claude Code
**Chains:** plume, monad, linea, hyperevm, sei, sonic

## Preflight

| Chain | Transfers | Date Range | Days |
|-------|-----------|------------|------|
| plume | 75M | 2025-03-05 → 2026-04-14 | 397 |
| monad | 148M | 2025-07-08 → 2026-04-12 | 190 |
| linea | 221M | 2023-07-14 → 2026-04-14 | 1,006 |
| hyperevm | 223M | 2025-02-18 → 2026-04-14 | 421 |
| sei | 283M | 2024-05-27 → 2026-04-13 | 687 |
| sonic | 403M | 2024-12-05 → 2026-04-14 | 493 |

**Total transfers:** ~1.35B

## Bug Fix: SUM Overflow

Both models initially failed with `Value overflow in a SUM aggregate`. Root cause: junk/spam tokens with `amount_raw` values near NUMBER(38,0) limit (~10^38). Six chains had 1,304 rows total with `amount_raw > 1e35`.

**Fix:** Added `AND amount_raw < 1e36` filter to `source_transfers` CTE in both models. This filters 0.0001% of rows — all definitively artificial (no legitimate token transfer exceeds 10^36 raw units).

## Run Results

### Full Backfill (first run)

| Metric | delete+insert | merge |
|--------|---------------|-------|
| Rows | 135,785,110 | 135,785,110 |
| Wall time | 101s | 87s |
| CTAS time | 85.0s | 68.5s |
| CTAS GB scanned | 215.8 | 215.7 |
| DELETE/MERGE time | 1.4s (0 rows) | 12.0s |
| INSERT time | 6.9s | (included in MERGE) |

Note: Merge CTAS was faster due to Snowflake result cache from the first model's scan. DELETE was 0 rows (expected — all new chains). The relevant DML comparison: d+i DELETE+INSERT = 8.3s vs merge = 12.0s.

## Per-Chain Row Counts

| Chain | Rows |
|-------|------|
| linea | 64,159,074 |
| sei | 24,513,412 |
| sonic | 15,845,840 |
| hyperevm | 12,972,082 |
| plume | 10,270,488 |
| monad | 8,024,214 |
| **Total** | **135,785,110** |

## Data Parity

- Row count match: **YES** (135,785,110 = 135,785,110)
- Balance mismatches: **0**
- Flow mismatches: **0**
- Missing rows: **0**

## Strategy Comparison

Both strategies produce identical data. On first run (all INSERTs), merge was faster overall (87s vs 101s) but this is likely cache-assisted. DML cost: d+i (8.3s) < merge (12.0s). Incremental comparison deferred to later groups.

## Query Chain

### delete+insert

| Phase | Query ID | Duration | Rows | GB Scanned |
|-------|----------|----------|------|------------|
| USE WAREHOUSE | 01c3b5c4...09236 | 0.1s | - | - |
| Existing chains | 01c3b5c4...05fb2 | 0.1s | 2 | 0.0 |
| Source chains | 01c3b5c4...06f36 | 1.9s | 6 | 26.8 |
| Bridge table | 01c3b5c4...07af6 | 1.8s | 6 | 0.0 |
| Pre-hook warehouse | 01c3b5c4...06fa6 | 0.0s | - | - |
| **CTAS staging** | 01c3b5c4...092de | **85.0s** | **135,785,110** | **215.8** |
| BEGIN | 01c3b5c5...08cea | 0.2s | - | - |
| DELETE | 01c3b5c5...0a602 | 1.4s | 0 | 0.2 |
| INSERT | 01c3b5c5...0c4ee | 6.9s | 135,785,110 | 4.3 |
| COMMIT | 01c3b5c5...0c58a | 0.7s | - | - |
| Clustering | 01c3b5c5...08dca | 0.0s | - | - |

### merge

| Phase | Query ID | Duration | Rows | GB Scanned |
|-------|----------|----------|------|------------|
| USE WAREHOUSE | 01c3b5c5...0d10a | 0.1s | - | - |
| Existing chains | 01c3b5c5...0a6c6 | 0.1s | 2 | 0.0 |
| Source chains | 01c3b5c5...098da | 0.8s | 6 | 26.8 |
| Bridge table | 01c3b5c5...0b602 | 2.2s | 12 | 0.0 |
| Pre-hook warehouse | 01c3b5c5...0d156 | 0.1s | - | - |
| **CTAS staging** | 01c3b5c5...0990e | **68.5s** | **135,785,110** | **215.7** |
| BEGIN | 01c3b5c7...0c77e | 0.2s | - | - |
| MERGE | 01c3b5c7...08fe2 | 12.0s | 135,785,110 | 4.5 |
| COMMIT | 01c3b5c7...0d2be | 0.6s | - | - |
| Clustering | 01c3b5c7...08fe6 | 0.1s | - | - |

## Next Steps

- [ ] Run `/validate-address-balances-for-chain` for each chain
- [ ] Proceed to Group 2 (kaia, avalanche, optimism, arbitrum) when ready
