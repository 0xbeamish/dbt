# Token Transfers Validation: Monad

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-27 | FAIL | Re-validated (Phases 1,2,4,5). 86 date gaps persist. 3,096 NULL from/to, 3,112 NULL amount_raw (ABI collision artifacts). Watermark current. |
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-25 | FAIL | Date gaps, NULL amount_raw, broken enriched view |

**Date:** 2026-03-27
**Status:** FAIL

## Phase 1: Coverage

| Source | Min Date | Max Date | Distinct Dates | Total Rows |
|--------|----------|----------|----------------|------------|
| decoded_events (token_transfer) | 2025-07-08 | 2026-03-25 | 175 | 132,905,955 |
| token_transfers | 2025-07-08 | 2026-03-25 | 175 | 132,905,955 |

- **Row parity:** Exact match (132,905,955 both sides) -- 0 extraction-filtered rows
- **Date gaps:** **86 missing days** (expected 261 days in range, only 175 present)
  - Gaps are in early history (Jul-Oct 2025); recent data (Nov 2025 onward) is continuous

## Phase 2: Extraction Quality

### Transfer Categories (Last 3 Days)
| Category | Count | Pct |
|----------|-------|-----|
| transfer | 2,443,529 | 97.87% |
| mint | 44,777 | 1.79% |
| burn | 8,505 | 0.34% |

### Event Names (Last 3 Days)
| Event Name | Count |
|------------|-------|
| Transfer | 2,496,811 |

100% standard ERC20 Transfer events.

## Phase 4: Data Integrity

### NULL Checks (Last 3 Days, 2,496,811 rows)
| Column | NULL Count | Pct | Status |
|--------|-----------|-----|--------|
| transaction_hash | 0 | 0% | PASS |
| from_address | 3,096 | 0.12% | NOTE |
| to_address | 3,096 | 0.12% | NOTE |
| amount_raw | 3,112 | 0.12% | NOTE |
| contract_address | 0 | 0% | PASS |

- **NULL from/to/amount breakdown:** Primarily from contract `0x188d586ddcf52439676ca21a244753fa19f9ea8e` (2,907 rows), `0xba1333333333a1ba1108e8412f11850a5c319ba9` (187 rows), `0xb09684f5486d1af80699bbc27f14dd5a905da873` (2 rows). These are ABI collision artifacts -- non-standard Transfer signatures that decode without parseable indexed parameters.

### Duplicates (Last 7 Days)
- **0 duplicates** on (transaction_hash, event_index) -- PASS

## Phase 5: Metadata Recency

| Chain | Synced Through | Last Synced At |
|-------|---------------|---------------|
| monad | 2026-03-26 14:15:17.651 | 2026-03-27 10:22:59.820 |

Watermark is current (same day as validation).

## FAIL Reasons

1. **Date gaps**: 86 missing days in early history (Jul-Oct 2025). Expected 261 days from 2025-07-08 to 2026-03-25, only 175 present.
2. **NULL from/to/amount**: 3,096 rows with NULL from_address and to_address, 3,112 with NULL amount_raw in recent 3-day window (0.12%). Known ABI collision artifacts.

## Recommended Actions

1. **Backfill early history gaps**: Run token_transfers for monad covering Jul-Oct 2025 to pick up the missing dates. Use `only_run_chains` and `fully_backfill_chains` vars to scope.
2. **Upstream gap investigation**: Determine if the 86 missing days are inherited from upstream decoded_events or token_transfers-specific.

## Legacy Comparison
- Legacy token_transfers table: exists (`PC_DBT_DB.PROD.FACT_MONAD_TOKEN_TRANSFERS`)
- compare_to_legacy test: **PASS** (73s)
- Columns verified: contract_address, from_address, to_address, amount_raw, block_timestamp
- amount_native: excluded (decimal source difference between nextgen and legacy)
- Stablecoin transfer tests: configured (not yet run)
- Stablecoin volume tests: configured (not yet run)
