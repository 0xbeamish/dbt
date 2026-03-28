# Token Transfers Validation: Plume

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-25 | PASS | Initial validation (with caveats on enriched view) |

**Date:** 2026-03-27
**Status:** PASS

## Coverage (recent 3 days)
- Token transfer rows: 242,076
- Upstream decoded_events rows: 242,076
- Match: Yes
- Duplicates: 0

## Extraction Quality
- Transfer categories: transfer 78%, mint 16%, burn 6%
- Event names: Transfer 100%
- NULL from_address: 0 (0.000%)
- NULL to_address: 0 (0.000%)
- NULL amount_raw: 0 (0.000%)
- NULL cause: N/A (no NULLs)


## Legacy Comparison
- Legacy token_transfers table: exists (`PC_DBT_DB.PROD.FACT_PLUME_TOKEN_TRANSFERS`)
- compare_to_legacy test: **PASS** (60s)
- Columns verified: contract_address, from_address, to_address, amount_raw, block_timestamp
- amount_native: excluded (decimal source difference between nextgen and legacy)

## Notes
- Classification refactored 2026-03-26: targeted Tether/Compound signatures only
- Gate macro removed — all chains enabled by default
- High mint activity (16%) is characteristic of Plume's token ecosystem
