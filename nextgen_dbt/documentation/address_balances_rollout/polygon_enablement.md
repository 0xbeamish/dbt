# Address Balances Enablement: polygon

**Date:** 2026-04-15
**Operator:** Claude Code

## Preflight

| Metric | Value |
|--------|-------|
| Token transfers | 10,452,228,189 rows |
| Date range | 2020-05-30 to 2026-04-15 |
| Warehouse | NEXTGEN_EVM_LARGE |

## Run Results

| Metric | Value |
|--------|-------|
| Rows | 2,631,459,016 |
| Wall time | 1,524.9s (25.4 min) |
| Total run time | 25 min 57s |

Largest materialization in the rollout. 10.5B transfers → 2.63B balance rows (4.0:1 compression).

## Next Steps

- [ ] Run `/validate-address-balances-for-chain polygon`
