# Token Transfers Validation: Soneium

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-27 | PASS | Initial validation — full phase coverage |

**Date:** 2026-03-27
**Status:** PASS

## Phase 1 - Coverage
- Decoded events (token_transfer category): 417,714,672 rows (2024-12-03 to 2026-03-26, 460 dates)
- Token transfers: 417,714,672 rows (2024-12-03 to 2026-03-26, 460 dates)
- Match: Yes (exact 1:1)
- Date gaps: 0

## Phase 2 - Extraction Quality
- Transfer categories (recent 3 days): transfer 90.87%, mint 5.50%, burn 3.63%
- Event names: Transfer 100%
- Distribution: Healthy

## Phase 4 - Integrity (recent 3 days, 748,510 rows)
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
- Legacy token_transfers table: not found
- compare_to_legacy test: N/A — No legacy table

## Notes
- Zero NULLs across all critical columns
- No duplicates detected
- Full date coverage with no gaps since chain genesis (2024-12-03)
