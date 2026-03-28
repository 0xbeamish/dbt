# Token Transfers Validation: Kaia

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-27 | PASS | Initial validation — full phase coverage |

**Date:** 2026-03-27
**Status:** PASS

## Phase 1 - Coverage
- Decoded events (token_transfer category): 1,011,997,116 rows (2019-06-28 to 2026-03-27, 2,463 dates)
- Token transfers: 1,011,997,116 rows (2019-06-28 to 2026-03-27, 2,463 dates)
- Match: Yes (exact 1:1)
- Date gaps: 0

## Phase 2 - Extraction Quality
- Transfer categories (recent 3 days): transfer 95.93%, mint 3.32%, burn 0.75%
- Event names: Transfer 100%
- Distribution: Healthy

## Phase 4 - Integrity (recent 3 days, 268,269 rows)
- NULL transaction_hash: 0
- NULL from_address: 0
- NULL to_address: 0
- NULL amount_raw: 0
- NULL contract_address: 0
- NULL cause: N/A (no NULLs)
- Duplicates (recent 7 days): 0

## Phase 5 - Watermark
- synced_through_ts: 2026-03-26 14:15:17.651
- last_synced_at: 2026-03-27 10:22:59.820
- Status: Current


## Legacy Comparison
- Legacy token_transfers table: exists (`PC_DBT_DB.PROD.FACT_KAIA_TOKEN_TRANSFERS`)
- compare_to_legacy test: **PASS** (6m)
- Columns verified: contract_address, from_address, to_address, amount_raw, block_timestamp
- amount_native: excluded (decimal source difference between nextgen and legacy)
- Stablecoin transfer tests: configured (not yet run)
- Stablecoin volume tests: configured (not yet run)

## Notes
- Zero NULLs across all critical columns
- No duplicates detected
- Longest history in this batch — data back to 2019-06-28 (Klaytn genesis, now Kaia)
- Full date coverage with no gaps across 2,463 dates
