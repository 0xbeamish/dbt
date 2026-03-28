# Token Transfers Validation: Worldchain

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-27 | PASS | Re-validated with full phase suite (Phases 1/2/4/5). Added full history coverage, watermark tracking, detailed NULL analysis |
| 2026-03-27 | PASS | Initial validation after classification refactor + full refresh all 26 chains |

**Date:** 2026-03-27
**Status:** PASS

## Phase 1 - Coverage
- Decoded events (token_transfer category): 2,145,624,074 rows
- Token transfers: 2,145,624,074 rows
- Match: Yes (exact)
- Date range: 2024-07-24 to 2026-03-27 (595 distinct dates, no gaps)

## Phase 2 - Extraction Quality
- Transfer categories (last 3 days):
  - transfer: 8,056,808 (87.42%)
  - mint: 1,133,304 (12.30%)
  - burn: 26,100 (0.28%)
- Event names: Transfer 100% (9,216,212 rows)

## Phase 4 - Integrity (last 3 days, 9,216,212 rows)
- NULL transaction_hash: 0
- NULL from_address: 27 (0.0003%)
- NULL to_address: 27 (0.0003%)
- NULL amount_raw: 31 (0.0003%)
- NULL contract_address: 0
- Duplicates (last 7 days): 0
- NULL cause: 27 rows with all three NULL (complete decode failure), 4 additional rows with only amount_raw NULL (partial decode)

## Phase 5 - Watermark
- synced_through_ts: 2026-03-26 14:15:17.651
- last_synced_at: 2026-03-27 10:22:59.820


## Legacy Comparison
- Legacy token_transfers table: not found
- compare_to_legacy test: N/A — No legacy table

## Notes
- Classification refactored 2026-03-26: targeted Tether/Compound signatures only
- Gate macro removed — all chains enabled by default
- High mint activity (12.3%) characteristic of Worldchain -- significantly above other chains (~1-2%)
