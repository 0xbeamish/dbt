# Token Transfers Validation: Abstract

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-27 | PASS | Re-validated (Phases 1,2,4,5). Exact row parity (644M), 513 dates, 0 gaps, 0 NULLs, 0 dupes. Watermark current. |
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-25 | PASS | Initial validation |

**Date:** 2026-03-27
**Status:** PASS

## Phase 1: Coverage

| Source | Min Date | Max Date | Distinct Dates | Total Rows |
|--------|----------|----------|----------------|------------|
| decoded_events (token_transfer) | 2024-10-30 | 2026-03-26 | 513 | 643,632,924 |
| token_transfers | 2024-10-30 | 2026-03-26 | 513 | 643,632,924 |

- **Row parity:** Exact match (643,632,924 both sides) -- 0 extraction-filtered rows
- **Date gaps:** 0 (none missing)

## Phase 2: Extraction Quality

### Transfer Categories (Last 3 Days)
| Category | Count | Pct |
|----------|-------|-----|
| transfer | 2,057,330 | 99.58% |
| mint | 6,225 | 0.30% |
| burn | 2,490 | 0.12% |

### Event Names (Last 3 Days)
| Event Name | Count |
|------------|-------|
| Transfer | 2,066,045 |

100% standard ERC20 Transfer events.

## Phase 4: Data Integrity

### NULL Checks (Last 3 Days, 2,066,045 rows)
| Column | NULL Count | Pct | Status |
|--------|-----------|-----|--------|
| transaction_hash | 0 | 0% | PASS |
| from_address | 0 | 0% | PASS |
| to_address | 0 | 0% | PASS |
| amount_raw | 0 | 0% | PASS |
| contract_address | 0 | 0% | PASS |

### Duplicates (Last 7 Days)
- **0 duplicates** on (transaction_hash, event_index) -- PASS

## Phase 5: Metadata Recency

| Chain | Synced Through | Last Synced At |
|-------|---------------|---------------|
| abstract | 2026-03-26 14:15:17.651 | 2026-03-27 10:22:59.820 |

Watermark is current (same day as validation).

## Summary

| Phase | Result |
|-------|--------|
| Coverage | PASS -- exact row parity, no date gaps, 513 dates |
| Extraction Quality | PASS -- clean category distribution (99.6% transfer, 0.3% mint, 0.1% burn) |
| Data Integrity | PASS -- 0 NULLs on all critical columns, 0 duplicates |
| Metadata Recency | PASS -- watermark current |

**Overall: PASS**

## Legacy Comparison
- Legacy token_transfers table: exists (`PC_DBT_DB.PROD.FACT_ABSTRACT_TOKEN_TRANSFERS`)
- compare_to_legacy test: **PASS** (93s)
- Columns verified: contract_address, from_address, to_address, amount_raw, block_timestamp
- amount_native: excluded (decimal source difference between nextgen and legacy)
