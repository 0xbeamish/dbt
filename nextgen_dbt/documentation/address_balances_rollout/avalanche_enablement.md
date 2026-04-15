# Address Balances Enablement: avalanche

**Date:** 2026-04-15
**Operator:** Claude Code

## Preflight

| Metric | Value |
|--------|-------|
| Token transfers | 1,250,076,541 rows |
| Date range | 2020-09-23 to 2026-04-15 |
| Warehouse | NEXTGEN_EVM_LARGE |

## Run Results

### Attempt 1 — FAILED

SUM overflow (`100058 (22000): Value overflow in a SUM aggregate`) caused by junk contract `0xedb4b06759e581a02f280816f19273523ff81069` — 1,189 transfers with individual amounts up to 1e33, cumulative SUM ~7e38 exceeding NUMBER(38,0).

**Fix applied:** Tightened `amount_raw` filter from `< 1e36` to `< 1e30`. Verified zero legitimate stablecoins have individual transfers >= 1e30. This allows up to 1 trillion tokens (18 decimals) per transfer.

### Attempt 2 (with fix) — SUCCESS

| Metric | Value |
|--------|-------|
| Rows | 185,698,974 |
| Wall time | 114.2s (1.9 min) |
| Total run time | 2 min 31s |

## Scale Context

| Chain | Transfers | Balance Rows | Ratio | d+i time |
|-------|-----------|-------------|-------|----------|
| kaia | 1.01B | 173.8M | 5.8:1 | 90s |
| **avalanche** | **1.25B** | **185.7M** | **6.7:1** | **114s** |
| optimism | 2.17B | 479.3M | 4.5:1 | 271s |

## Bug Fix

The `amount_raw < 1e36` filter was insufficient — contracts with many large-but-under-1e36 transfers could still overflow NUMBER(38,0) in aggregate. Lowered to `< 1e30`. This affects all chains going forward. 20+ junk contracts across ethereum, bsc, base, worldchain, and avalanche were identified as overflow risks.

## Next Steps

- [ ] Run `/validate-address-balances-for-chain avalanche`
- [ ] If validation passes, the chain is production-ready
