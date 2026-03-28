# Token Transfers Validation: Plasma

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-27 | PASS | Re-validated (Phases 1,2,4,5). Exact row parity (753M), 201 dates, 0 gaps, 5 NULL from/to/amount (ABI collision), 0 dupes. Watermark current. |
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-25 | PASS | Initial validation |

**Date:** 2026-03-27
**Status:** PASS

## Phase 1: Coverage

| Source | Min Date | Max Date | Distinct Dates | Total Rows |
|--------|----------|----------|----------------|------------|
| decoded_events (token_transfer) | 2025-09-08 | 2026-03-27 | 201 | 753,450,350 |
| token_transfers | 2025-09-08 | 2026-03-27 | 201 | 753,450,350 |

- **Row parity:** Exact match (753,450,350 both sides) -- 0 extraction-filtered rows
- **Date gaps:** 0 (none missing)

## Phase 2: Extraction Quality

### Transfer Categories (Last 3 Days)
| Category | Count | Pct |
|----------|-------|-----|
| transfer | 509,092 | 95.58% |
| mint | 15,988 | 3.00% |
| burn | 7,540 | 1.42% |

### Event Names (Last 3 Days)
| Event Name | Count |
|------------|-------|
| Transfer | 532,620 |

100% standard ERC20 Transfer events.

## Phase 4: Data Integrity

### NULL Checks (Last 3 Days, 532,620 rows)
| Column | NULL Count | Pct | Status |
|--------|-----------|-----|--------|
| transaction_hash | 0 | 0% | PASS |
| from_address | 5 | <0.01% | NOTE |
| to_address | 5 | <0.01% | NOTE |
| amount_raw | 5 | <0.01% | NOTE |
| contract_address | 0 | 0% | PASS |

- **NULL cause:** 5 rows with NULL from/to/amount -- ABI collision artifacts (nonstandard Transfer signatures). Negligible volume (<0.01%).

### Duplicates (Last 7 Days)
- **0 duplicates** on (transaction_hash, event_index) -- PASS

## Phase 5: Metadata Recency

| Chain | Synced Through | Last Synced At |
|-------|---------------|---------------|
| plasma | 2026-03-26 14:15:17.651 | 2026-03-27 10:22:59.820 |

Watermark is current (same day as validation).

## Summary

| Phase | Result |
|-------|--------|
| Coverage | PASS -- exact row parity, no date gaps, 201 dates |
| Extraction Quality | PASS -- clean category distribution (96% transfer, 3% mint, 1% burn) |
| Data Integrity | PASS -- 5 NULL from/to/amount (ABI collision, <0.01%), 0 duplicates |
| Metadata Recency | PASS -- watermark current |

**Overall: PASS**

## Legacy Comparison
- Legacy token_transfers table: exists (`PC_DBT_DB.PROD.FACT_PLASMA_TOKEN_TRANSFERS`)
- compare_to_legacy test: **PASS** (8m)
- Columns verified: contract_address, from_address, to_address, amount_raw, block_timestamp
- amount_native: excluded (decimal source difference between nextgen and legacy)
- Stablecoin transfer tests: configured (not yet run)
- Stablecoin volume tests: configured (not yet run)
