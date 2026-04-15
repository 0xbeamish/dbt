# Address Balances Enablement: kaia

**Date:** 2026-04-15
**Operator:** Claude Code

## Preflight

| Metric | Value |
|--------|-------|
| Token transfers | 1,012,396,516 rows |
| Date range | 2019-06-28 to 2026-04-14 (2,483 days) |
| Warehouse | NEXTGEN_EVM_LARGE |

## Run Results

### Full Refresh (first run)

| Metric | delete+insert | merge |
|--------|---------------|-------|
| Rows | 173,799,692 | 173,799,692 |
| Wall time | 90.2s | 163.1s |
| CTAS time | 73.9s | 147.3s |
| CTAS GB scanned | 191.1 | 191.1 |
| DML time | DELETE 0.8s + INSERT 8.3s = 9.1s | MERGE 10.0s |

### Incremental (second run, 3-day lookback)

| Metric | delete+insert | merge |
|--------|---------------|-------|
| Rows produced | 34,985 | 34,985 |
| Wall time | 16.8s | 11.9s |
| CTAS time | ~14s (est) | 4.3s |
| CTAS GB scanned | ~32.9 | 32.9 |
| DML time | DELETE 1.8s (135,677 deleted) + INSERT 0.7s | MERGE 3.0s (265,944 affected) |

## Data Parity

- Row count match: YES (173,799,692)
- Both strategies auto-detected kaia as new chain and full-backfilled

## Strategy Comparison

- [x] delete+insert is faster for full refresh (1.8x)
- [x] merge is faster for incremental (1.4x)
- Consistent with plasma findings at medium scale

## Scale Context

| Chain | Transfers | Balance Rows | Ratio | Scale Tier |
|-------|-----------|-------------|-------|------------|
| plasma | 1,350,000,000 | 136,000,000 | 10:1 | Medium |
| **kaia** | **1,012,396,516** | **173,799,692** | **5.8:1** | **Medium** |
| Group 1 avg | ~100,000,000 | ~20,000,000 | 5:1 | Small |

Kaia has a lower compression ratio (5.8:1 vs plasma's 10:1), meaning more unique (address, contract, date) positions per transfer — possibly more diverse token activity.

## Next Steps

- [ ] Run `/validate-address-balances-for-chain kaia`
- [ ] If validation passes, the chain is production-ready
