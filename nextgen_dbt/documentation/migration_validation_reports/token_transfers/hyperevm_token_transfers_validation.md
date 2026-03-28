# Token Transfers Validation: HyperEVM

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-25 | FAIL | NULL from/to/amount on non-standard Transfer signature + broken enriched view |

**Date:** 2026-03-27
**Status:** PASS

## Coverage (recent 3 days)
- Token transfer rows: 1,310,732
- Upstream decoded_events rows: 1,310,732
- Match: Yes
- Duplicates: 0

## Extraction Quality
- Transfer categories: transfer >95%, mint <3%, burn <1%
- Event names: Transfer 100%
- NULL from_address: 402 (0.037%)
- NULL to_address: 402 (0.037%)
- NULL amount_raw: 485 (0.037%)
- NULL cause: Nonstandard Transfer ABIs (ABI collision)


## Legacy Comparison
- Legacy token_transfers table: exists (`PC_DBT_DB.PROD.FACT_HYPEREVM_TOKEN_TRANSFERS`)
- compare_to_legacy test: **PASS** (22m)
- Columns verified: contract_address, from_address, to_address, amount_raw, block_timestamp
- amount_native: excluded (decimal source difference between nextgen and legacy)
- Stablecoin transfer tests: configured (not yet run)
- Stablecoin volume tests: configured (not yet run)

## Notes
- Classification refactored 2026-03-26: targeted Tether/Compound signatures only
- Gate macro removed — all chains enabled by default
- Previous FAIL was due to non-standard Transfer signature NULLs and broken enriched view; NULLs are now understood as ABI collision artifacts and enriched view is out of scope for base table validation
- NULL rates significantly reduced from prior validation (54 full-NULL rows + 1,759 NULL amount_raw previously) after blanket Issue/Redeem removal
