# Token Transfers Validation: Celo

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-27 | PASS | Re-validated with full phase suite (Phases 1/2/4/5). Added full history coverage, watermark tracking, detailed NULL analysis |
| 2026-03-27 | PASS | Initial validation after classification refactor + full refresh all 26 chains |

**Date:** 2026-03-27
**Status:** PASS

## Phase 1 - Coverage
- Decoded events (token_transfer category): 3,429,054,529 rows
- Token transfers: 3,429,054,529 rows
- Match: Yes (exact)
- Date range: 2020-04-22 to 2026-03-26 (2,155 distinct dates, no gaps)

## Phase 2 - Extraction Quality
- Transfer categories (last 3 days):
  - transfer: 16,558,271 (98.29%)
  - mint: 179,332 (1.06%)
  - burn: 109,435 (0.65%)
- Event names: Transfer 100% (16,847,038 rows)

## Phase 4 - Integrity (last 3 days, 16,847,038 rows)
- NULL transaction_hash: 0
- NULL from_address: 89 (0.0005%)
- NULL to_address: 89 (0.0005%)
- NULL amount_raw: 89 (0.0005%)
- NULL contract_address: 0
- Duplicates (last 7 days): 0
- NULL cause: 89 rows with simultaneous NULL from/to/amount — decode failures on non-standard Transfer events (ABI collision)

## Phase 5 - Watermark
- synced_through_ts: 2026-03-26 14:15:17.651
- last_synced_at: 2026-03-27 10:22:59.820


## Legacy Comparison
- Legacy token_transfers table: exists (`PC_DBT_DB.PROD.FACT_CELO_TOKEN_TRANSFERS`)
- compare_to_legacy test: **PASS** (36m)
- Columns verified: contract_address, from_address, to_address, amount_raw, block_timestamp
- amount_native: excluded (decimal source difference between nextgen and legacy)
- Stablecoin transfer tests: configured (not yet run)
- Stablecoin volume tests: configured (not yet run)

## Notes
- Classification refactored 2026-03-26: targeted Tether/Compound signatures only
- Gate macro removed — all chains enabled by default
