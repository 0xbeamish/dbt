# Token Transfers Validation: Unichain

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-25 | PASS | Initial validation |

**Date:** 2026-03-27
**Status:** PASS

## Coverage (recent 3 days)
- Token transfer rows: 392,208
- Upstream decoded_events rows: 392,208
- Match: Yes
- Duplicates: 0

## Extraction Quality
- Transfer categories: transfer >95%, mint <3%, burn <1%
- Event names: Transfer 100%
- NULL from_address: 8,529 (2.175%)
- NULL to_address: 8,529 (2.175%)
- NULL amount_raw: 8,529 (2.175%)
- NULL cause: Nonstandard Transfer ABIs (ABI collision)


## Legacy Comparison
- Legacy token_transfers table: exists (`PC_DBT_DB.PROD.FACT_UNICHAIN_TOKEN_TRANSFERS`)
- compare_to_legacy test: **PASS** (24m)
- Columns verified: contract_address, from_address, to_address, amount_raw, block_timestamp
- amount_native: excluded (decimal source difference between nextgen and legacy)

## Notes
- Classification refactored 2026-03-26: targeted Tether/Compound signatures only
- Gate macro removed — all chains enabled by default
- Unichain has the highest NULL rate (2.175%) among all chains due to ABI collision prevalence
- Previous NULL amount_raw count (11,177 in prior validation) was from Redeem events; after classification refactor removing blanket Issue/Redeem, NULLs are now purely ABI collision artifacts
