# Token Transfers Validation: zkSync

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-27 | PASS | Re-validated with full phase suite (Phases 1/2/4/5). Added full history coverage, watermark tracking, detailed NULL analysis |
| 2026-03-27 | PASS | Initial validation after classification refactor + full refresh all 26 chains |

**Date:** 2026-03-27
**Status:** PASS

## Phase 1 - Coverage
- Decoded events (token_transfer category): 2,166,686,712 rows
- Token transfers: 2,166,686,712 rows
- Match: Yes (exact)
- Date range: 2023-02-15 to 2026-03-27 (1,137 distinct dates, no gaps)

## Phase 2 - Extraction Quality
- Transfer categories (last 3 days):
  - transfer: 212,696 (96.48%)
  - mint: 3,920 (1.78%)
  - burn: 3,834 (1.74%)
- Event names: Transfer 100% (220,450 rows)

## Phase 4 - Integrity (last 3 days, 220,450 rows)
- NULL transaction_hash: 0
- NULL from_address: 1,201 (0.545%)
- NULL to_address: 1,201 (0.545%)
- NULL amount_raw: 1,201 (0.545%)
- NULL contract_address: 0
- Duplicates (last 7 days): 0
- NULL cause: All 1,201 NULL rows are from a single contract (`0xb4ab2ff34fadc774aff45f1c4566cb5e16bd4867`) with simultaneous NULL from/to/amount — decode failures on non-standard Transfer events (ABI collision)

## Phase 5 - Watermark
- synced_through_ts: 2026-03-26 14:15:17.651
- last_synced_at: 2026-03-27 10:22:59.820


## Legacy Comparison
- Legacy token_transfers table: not found
- compare_to_legacy test: N/A — No legacy table

## Notes
- Classification refactored 2026-03-26: targeted Tether/Compound signatures only
- Gate macro removed — all chains enabled by default
