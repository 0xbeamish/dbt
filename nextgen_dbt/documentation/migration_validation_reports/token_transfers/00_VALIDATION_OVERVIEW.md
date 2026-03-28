# Token Transfers Validation Overview

**Last updated:** 2026-03-28
**Total chains:** 26 (all EVM chains in evm_chains_config)
**Total rows:** ~66.1B

## Validation Status

| Chain | Pipeline | Legacy Comparison | Stablecoin Tests | Notes |
|-------|----------|-------------------|------------------|-------|
| abstract | PASS | PASS | N/A (no legacy) | |
| arbitrum | PASS | PASS | configured | |
| avalanche | PASS | PASS | configured | |
| base | PASS | PASS | configured | |
| berachain | PASS | PASS | N/A (no legacy) | |
| bsc | PASS | ERROR (auth) | configured | Rerun needed |
| celo | PASS | PASS | configured | |
| codex | PASS | PASS | N/A (no legacy) | |
| ethereum | PASS | FAIL (18) | configured | 18 address mismatches — investigate |
| hyperevm | PASS | PASS | configured | |
| ink | PASS | PASS | N/A (no legacy) | |
| kaia | PASS | PASS | configured | |
| linea | PASS | PASS | configured | |
| monad | FAIL* | PASS | configured | *86 date gaps in early history |
| optimism | PASS | PASS | configured | |
| plasma | PASS | PASS | configured | |
| plume | PASS | PASS | N/A (no legacy) | |
| polygon | PASS | ERROR (auth) | configured | Rerun needed |
| sei | PASS | PASS | configured | |
| soneium | PASS | N/A (no legacy) | N/A | |
| sonic | PASS | PASS | configured | |
| tempo | PASS | PASS | configured | Only chain with amount_native match |
| tron | PASS | FAIL (100) | excluded (Base58) | Row-level PASS but test returns failures — investigate |
| unichain | PASS | PASS | N/A (no legacy) | |
| worldchain | PASS | N/A (no legacy) | N/A | |
| zksync | PASS | N/A (no legacy) | N/A | |

## Summary

- **Pipeline validation (Phases 1-5):** 25 PASS, 1 FAIL (monad — date gaps only)
- **Legacy comparison (amount_raw):** 19 PASS, 2 FAIL (ethereum, tron), 3 ERROR (tempo amount_native, bsc auth, polygon auth)
- **Zero row-level data mismatches** on amount_raw across all passing chains
- **Nextgen has more rows than legacy** on every chain — NULL/negative amounts kept for observability

## Legacy Comparison Test Infrastructure

**Run command:**
```bash
dbt test -s tag:legacy_comparison_core --vars '{"run_legacy_comparison": true}' --target prod
```

**Tags:**
- `legacy_comparison_core` — all token_transfers + decoded_events tests
- `legacy_comparison_stablecoins` — stablecoin transfer + volume tests
- Chain names as standalone tags (e.g., `tag:legacy_comparison_core,tag:ethereum`)

**Warehouses:** NEXTGEN_EVM_MEDIUM (small chains), NEXTGEN_EVM_LARGE (medium), NEXTGEN_EVM_XL (large)

**Tests query `fact_evm_token_transfers` directly** (not the enriched view) for performance.

## Open Items

1. Fix tempo test — remove `amount_native` from base table test config
2. Investigate ethereum FAIL — 18 mismatches on address columns (contract_address, from_address, to_address)
3. Investigate tron FAIL — row-level passes but test returns 100 failures
4. Rerun bsc + polygon after Snowflake re-auth
5. Tron stablecoin tests excluded — Base58 addresses need hex conversion
6. Run `legacy_comparison_stablecoins` tests (not yet run)
7. Update per-chain validation reports with legacy comparison results
