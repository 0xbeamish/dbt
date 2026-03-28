# Token Transfers Validation: Ethereum

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-27 | PASS | Re-validated with full phase suite (Phases 1/2/4/5). Added full history coverage, watermark tracking, detailed NULL pattern analysis (two distinct patterns found) |
| 2026-03-27 | PASS | Initial validation after classification refactor + full refresh all 26 chains |

**Date:** 2026-03-27
**Status:** PASS

## Phase 1 - Coverage
- Decoded events (token_transfer category): 3,065,665,387 rows
- Token transfers: 3,065,665,387 rows
- Match: Yes (exact)
- Date range: 2015-08-11 to 2026-03-27 (3,798 distinct dates, no gaps)

## Phase 2 - Extraction Quality
- Transfer categories (last 3 days):
  - transfer: 10,183,776 (96.91%)
  - mint: 252,983 (2.41%)
  - burn: 71,655 (0.68%)
- Event names: Transfer 10,508,411, Issue 2, Redeem 1

## Phase 4 - Integrity (last 3 days, 10,508,414 rows)
- NULL transaction_hash: 0
- NULL from_address: 5,553 (0.053%)
- NULL to_address: 5,553 (0.053%)
- NULL amount_raw: 6,504 (0.062%)
- NULL contract_address: 0
- Duplicates (last 7 days): 0
- NULL cause: Two distinct patterns:
  - 5,553 rows: all three fields NULL simultaneously (complete decode failure on non-standard ABIs)
  - 951 rows: only amount_raw NULL, from/to addresses extracted (partial decode — addresses in indexed topics, amount in non-standard data encoding)

## Phase 5 - Watermark
- synced_through_ts: 2026-03-26 14:15:17.651
- last_synced_at: 2026-03-27 10:22:59.820


## Legacy Comparison
- Legacy token_transfers table: exists (`PC_DBT_DB.PROD.FACT_ETHEREUM_TOKEN_TRANSFERS`)
- compare_to_legacy test: **FAIL** (49m)
- Columns verified: contract_address, from_address, to_address, amount_raw, block_timestamp
- amount_native: excluded (decimal source difference between nextgen and legacy)
- Notes: 18 mismatches on address columns (contract_address, from_address, to_address) — investigate
- Stablecoin transfer tests: configured (not yet run)
- Stablecoin volume tests: configured (not yet run)

## Notes
- Classification refactored 2026-03-26: targeted Tether/Compound signatures only
- Gate macro removed — all chains enabled by default
- Ethereum has the highest NULL rate (0.06%) among validated chains, expected given its contract diversity
- Multi-signature extraction confirmed working: Issue (2) and Redeem (1) alongside Transfer
