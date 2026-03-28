# Token Transfers Validation: Sei

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-27 | PASS | Re-validated (Phases 1,2,4,5). Exact row parity (281M), 670 dates, 0 gaps, 1,406 NULL from/to (ABI collision, 0.38%), 0 dupes. Watermark current. |
| 2026-03-27 | PASS | Initial validation after classification refactor + full refresh |

**Date:** 2026-03-27
**Status:** PASS

## Phase 1: Coverage

| Source | Min Date | Max Date | Distinct Dates | Total Rows |
|--------|----------|----------|----------------|------------|
| decoded_events (token_transfer) | 2024-05-27 | 2026-03-27 | 670 | 281,343,078 |
| token_transfers | 2024-05-27 | 2026-03-27 | 670 | 281,343,078 |

- **Row parity:** Exact match (281,343,078 both sides) -- 0 extraction-filtered rows
- **Date gaps:** 0 (none missing; 670 expected, 670 present)

## Phase 2: Extraction Quality

### Transfer Categories (Last 3 Days)
| Category | Count | Pct |
|----------|-------|-----|
| transfer | 370,400 | 99.33% |
| mint | 2,071 | 0.56% |
| burn | 435 | 0.12% |

### Event Names (Last 3 Days)
| Event Name | Count |
|------------|-------|
| Transfer | 372,906 |

100% standard ERC20 Transfer events.

## Phase 4: Data Integrity

### NULL Checks (Last 3 Days, 372,906 rows)
| Column | NULL Count | Pct | Status |
|--------|-----------|-----|--------|
| transaction_hash | 0 | 0% | PASS |
| from_address | 1,406 | 0.38% | NOTE |
| to_address | 1,406 | 0.38% | NOTE |
| amount_raw | 1,407 | 0.38% | NOTE |
| contract_address | 0 | 0% | PASS |

- **NULL from/to/amount breakdown:** Primarily from contract `0x170e0c91ffa71dc3c16d43f754b3aece688470c8` (1,382 rows), `0x75e9ea2c01b0ce74c22f0e5d02cec57d8e5abe81` (23 rows), `0x7f51575f486e26f83e575a3fe77db71032e4d124` (1 row). These are ABI collision artifacts -- non-standard Transfer signatures that decode without parseable indexed parameters.

### Duplicates (Last 7 Days)
- **0 duplicates** on (transaction_hash, event_index) -- PASS

## Phase 5: Metadata Recency

| Chain | Synced Through | Last Synced At |
|-------|---------------|---------------|
| sei | 2026-03-26 14:15:17.651 | 2026-03-27 10:22:59.820 |

Watermark is current (same day as validation).

## Summary

| Phase | Result |
|-------|--------|
| Coverage | PASS -- exact row parity, no date gaps, 670 dates |
| Extraction Quality | PASS -- clean category distribution (99.3% transfer, 0.6% mint, 0.1% burn) |
| Data Integrity | PASS -- 1,406 NULL from/to (ABI collision, 0.38%), 0 duplicates |
| Metadata Recency | PASS -- watermark current |

**Overall: PASS**

The NULL from/to/amount rows (0.38%) are consistent with the ABI collision pattern seen on other chains (monad, plasma). These are non-standard Transfer event signatures where indexed parameters cannot be parsed. Not a pipeline defect.

## Legacy Comparison
- Legacy token_transfers table: exists (`PC_DBT_DB.PROD.FACT_SEI_TOKEN_TRANSFERS`)
- compare_to_legacy test: **PASS** (3.5m)
- Columns verified: contract_address, from_address, to_address, amount_raw, block_timestamp
- amount_native: excluded (decimal source difference between nextgen and legacy)
- Stablecoin transfer tests: configured (not yet run)
- Stablecoin volume tests: configured (not yet run)
