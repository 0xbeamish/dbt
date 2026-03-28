# Token Transfers Validation: Arbitrum

**Date:** 2026-03-28
**Status:** PASS (legacy comparison only — full validation pending)

## Legacy Comparison
- Legacy token_transfers table: exists (`PC_DBT_DB.PROD.FACT_ARBITRUM_TOKEN_TRANSFERS`)
- compare_to_legacy test: **PASS** (51m)
- Columns verified: contract_address, from_address, to_address, amount_raw, block_timestamp
- amount_native: excluded (decimal source difference between nextgen and legacy)
- Row counts: nextgen > legacy on full days (+2,401 / +2,484 on Mar 24-25) — NULL/negative amounts kept for observability
- Stablecoin transfer tests: configured (not yet run)
- Stablecoin volume tests: configured (not yet run)

## Notes
- Full pipeline validation (Phases 1-5) not yet run — only legacy comparison completed
- Arbitrum is a large chain (~2.86B token transfer rows) — uses NEXTGEN_EVM_XL warehouse for tests
