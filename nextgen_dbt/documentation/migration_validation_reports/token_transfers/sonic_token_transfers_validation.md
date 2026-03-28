# Token Transfers Validation: Sonic

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-27 | PASS | Initial validation — full phase coverage |

**Date:** 2026-03-27
**Status:** PASS

## Phase 1 - Coverage
- Decoded events (token_transfer category): 401,116,829 rows (2024-12-05 to 2026-03-25, 476 dates)
- Token transfers: 401,116,829 rows (2024-12-05 to 2026-03-25, 476 dates)
- Match: Yes (exact 1:1)
- Date gaps: 0

## Phase 2 - Extraction Quality
- Transfer categories (recent 3 days): transfer 93.35%, mint 3.64%, burn 3.01%
- Event names: Transfer 99.99%, Redeem <0.01% (1 row)
- Distribution: Healthy

## Phase 4 - Integrity (recent 3 days, 221,886 rows)
- NULL transaction_hash: 0
- NULL from_address: 143 (0.064%)
- NULL to_address: 143 (0.064%)
- NULL amount_raw: 143 (0.064%)
- NULL contract_address: 0
- NULL cause: Nonstandard Transfer ABIs (ABI collision)
- Duplicates (recent 7 days): 0

## Phase 5 - Watermark
- synced_through_ts: 2026-03-26 14:15:17.651
- last_synced_at: 2026-03-27 10:22:59.820
- Status: Current


## Legacy Comparison
- Legacy token_transfers table: exists (`PC_DBT_DB.PROD.FACT_SONIC_TOKEN_TRANSFERS`)
- compare_to_legacy test: **PASS** (40s)
- Columns verified: contract_address, from_address, to_address, amount_raw, block_timestamp
- amount_native: excluded (decimal source difference between nextgen and legacy)
- Stablecoin transfer tests: configured (not yet run)
- Stablecoin volume tests: configured (not yet run)

## Notes
- Low NULL rate (0.064%) from ABI collision artifacts, consistent with other chains
- No duplicates detected
- Full date coverage with no gaps since chain genesis (2024-12-05)
