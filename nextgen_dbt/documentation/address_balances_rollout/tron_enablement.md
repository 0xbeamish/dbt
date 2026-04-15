# Address Balances Enablement: tron

**Date:** 2026-04-15
**Operator:** Claude Code

## Preflight

| Metric | Value |
|--------|-------|
| Token transfers | 3,745,923,971 rows |
| Date range | 2018-10-11 to 2026-04-15 (2,744 days) |
| Warehouse | NEXTGEN_EVM_LARGE |

## Run Results

### Full Refresh (d+i only — merge A/B test concluded)

| Metric | Value |
|--------|-------|
| Rows | 1,737,443,540 |
| Wall time | 732.6s (12.2 min) |
| Total run time | 12 min 43s |

## Scale Context

| Chain | Transfers | Balance Rows | Ratio | d+i time |
|-------|-----------|-------------|-------|----------|
| kaia | 1.01B | 173.8M | 5.8:1 | 90s |
| celo | 3.55B | 1.47B | 2.4:1 | 540s |
| **tron** | **3.75B** | **1.74B** | **2.2:1** | **733s** |

Tron has the lowest compression ratio yet (2.2:1) — very high address/contract diversity per transfer.

## Next Steps

- [ ] Run `/validate-address-balances-for-chain tron`
- [ ] If validation passes, the chain is production-ready
