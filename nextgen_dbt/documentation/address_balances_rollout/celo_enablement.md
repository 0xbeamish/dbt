# Address Balances Enablement: celo

**Date:** 2026-04-15
**Operator:** Claude Code

## Preflight

| Metric | Value |
|--------|-------|
| Token transfers | 3,550,212,496 rows |
| Date range | 2020-04-22 to 2026-04-13 (2,183 days) |
| Warehouse | NEXTGEN_EVM_LARGE |

## Run Results

### Full Refresh (first run)

| Metric | delete+insert | merge |
|--------|---------------|-------|
| Rows | 1,469,490,102 | 1,469,490,102 |
| Wall time | 540.0s (9 min) | 780.9s (13 min) |
| Total run time | 22 min 30s (both models + overhead) |

### Data Parity

- Row count match: YES (1,469,490,102)
- Both strategies auto-detected celo as new chain and full-backfilled

## Strategy Comparison

- [x] delete+insert is faster for full refresh (1.45x)
- Merge took 781s vs d+i 540s — gap widens at scale

## Scale Context

| Chain | Transfers | Balance Rows | Ratio | d+i time | merge time |
|-------|-----------|-------------|-------|----------|------------|
| tempo | ~500K | 250K | 2:1 | ~equal | ~equal |
| kaia | 1.01B | 173.8M | 5.8:1 | 90s | 163s |
| **celo** | **3.55B** | **1.47B** | **2.4:1** | **540s** | **781s** |

Celo has a very low compression ratio (2.4:1) — meaning most transfers create unique daily positions. This chain has exceptionally diverse token activity.

## Next Steps

- [ ] Run `/validate-address-balances-for-chain celo`
- [ ] If validation passes, the chain is production-ready
