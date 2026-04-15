# Address Balances Enablement: optimism

**Date:** 2026-04-15
**Operator:** Claude Code

## Preflight

| Metric | Value |
|--------|-------|
| Token transfers | 2,174,328,545 rows |
| Date range | 2021-11-11 to 2026-04-15 |
| Warehouse | NEXTGEN_EVM_LARGE |

## Run Results

### Full Refresh (d+i only)

| Metric | Value |
|--------|-------|
| Rows | 479,279,802 |
| Wall time | 271.2s (4.5 min) |
| Total run time | 5 min 8s |

## Scale Context

| Chain | Transfers | Balance Rows | Ratio | d+i time |
|-------|-----------|-------------|-------|----------|
| kaia | 1.01B | 173.8M | 5.8:1 | 90s |
| celo | 3.55B | 1.47B | 2.4:1 | 540s |
| tron | 3.75B | 1.74B | 2.2:1 | 733s |
| **optimism** | **2.17B** | **479.3M** | **4.5:1** | **271s** |

## Next Steps

- [ ] Run `/validate-address-balances-for-chain optimism`
- [ ] If validation passes, the chain is production-ready
