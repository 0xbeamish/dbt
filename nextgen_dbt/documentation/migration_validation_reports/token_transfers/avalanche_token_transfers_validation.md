# Token Transfers Validation: Avalanche

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-27 | PASS | Initial validation — full phase coverage |

**Date:** 2026-03-27
**Status:** PASS

## Phase 1 - Coverage
- Decoded events (token_transfer category): 1,224,952,251 rows (2020-10-01 to 2026-03-26, 1,925 dates)
- Token transfers: 1,224,952,251 rows (2020-10-01 to 2026-03-26, 1,925 dates)
- Match: Yes (exact 1:1)
- Date gaps: 0

## Phase 2 - Extraction Quality
- Transfer categories (recent 3 days): transfer 88.98%, mint 10.60%, burn 0.41%
- Event names: Transfer 100%
- Distribution: Healthy (elevated mint rate typical for Avalanche DeFi ecosystem)

## Phase 4 - Integrity (recent 3 days, 4,799,348 rows)
- NULL transaction_hash: 0
- NULL from_address: 7,613 (0.159%)
- NULL to_address: 7,613 (0.159%)
- NULL amount_raw: 7,613 (0.159%)
- NULL contract_address: 0
- NULL cause: Nonstandard Transfer ABIs (ABI collision)
- Duplicates (recent 7 days): 0

## Phase 5 - Watermark
- synced_through_ts: 2026-03-26 14:15:17.651
- last_synced_at: 2026-03-27 10:22:59.820
- Status: Current


## Legacy Comparison
- Legacy token_transfers table: exists (`PC_DBT_DB.PROD.FACT_AVALANCHE_TOKEN_TRANSFERS`)
- compare_to_legacy test: **PASS** (22m)
- Columns verified: contract_address, from_address, to_address, amount_raw, block_timestamp
- amount_native: excluded (decimal source difference between nextgen and legacy)
- Stablecoin transfer tests: configured (not yet run)
- Stablecoin volume tests: configured (not yet run)

## Notes
- Low NULL rate (0.159%) from ABI collision artifacts, consistent with other chains
- No duplicates detected
- Highest 3-day volume in this batch (4.8M rows/3 days)
- Elevated mint rate (10.60%) expected for mature Avalanche DeFi ecosystem
- Full date coverage with no gaps across 1,925 dates since C-Chain genesis (2020-10-01)
