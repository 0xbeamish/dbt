# Token Transfers Validation: Berachain

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-27 | PASS | Initial validation — full phase coverage |

**Date:** 2026-03-27
**Status:** PASS

## Phase 1 - Coverage
- Decoded events (token_transfer category): 1,392,106,960 rows (2025-01-20 to 2026-03-26, 411 dates)
- Token transfers: 1,392,106,960 rows (2025-01-20 to 2026-03-26, 411 dates)
- Match: Yes (exact 1:1)
- Date gaps: 0

## Phase 2 - Extraction Quality
- Transfer categories (recent 3 days): transfer 87.52%, mint 11.74%, burn 0.74%
- Event names: Transfer 100%
- Distribution: Healthy (elevated mint rate characteristic of Berachain DeFi activity)

## Phase 4 - Integrity (recent 3 days, 2,224,589 rows)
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
- Legacy token_transfers table: exists (`PC_DBT_DB.PROD.FACT_BERACHAIN_TOKEN_TRANSFERS`)
- compare_to_legacy test: **PASS** (31m)
- Columns verified: contract_address, from_address, to_address, amount_raw, block_timestamp
- amount_native: excluded (decimal source difference between nextgen and legacy)

## Notes
- Zero NULLs across all critical columns
- No duplicates detected
- Highest volume chain in this batch (1.39B rows)
- Elevated mint rate (11.74%) expected for Berachain ecosystem
- Full date coverage with no gaps since chain genesis (2025-01-20)
