# Address Balances Enablement: abstract

**Date:** 2026-04-16
**Operator:** Claude Code

## Preflight

| Metric | Value |
|--------|-------|
| Token transfers | 686,400,880 rows |
| Date range | 2024-10-30 to 2026-04-15 (532 days) |
| Warehouse | default (NEXTGEN_EVM_SMALL per model config) |

## Run Results

**Strategy:** delete+insert only (A/B test concluded).

| Metric | Value |
|--------|-------|
| Rows | 42,131,030 |
| Wall time | 62.0s |
| Total run time | 1 min 34s |

Auto-detection added abstract to `fully_backfill_chains` on first run.

## Scale Context

| Chain | Transfers | Balance Rows | Ratio | d+i Time |
|-------|-----------|--------------|-------|----------|
| soneium | 425.6M | 20.5M | 20.8:1 | (batch, ~57s) |
| **abstract** | **686.4M** | **42.1M** | **16.3:1** | **62.0s** |
| kaia | 1.01B | 173.8M | 5.8:1 | 90s |

Abstract compresses tighter than kaia (more repeat addresses/contracts per active day) but looser than batch 1's L2 cluster — consistent with a moderate-DeFi zkStack L2.

## Per-Chain Details

| Metric | Value |
|--------|-------|
| Balance rows | 42,131,030 |
| Unique addresses | 4,193,514 |
| Unique contracts | 48,012 |
| Active dates | 532 (matches token_transfers exactly) |

## Next Steps

- [x] Run `/validate-address-balances-for-chain abstract` (see `abstract_validation.md`)
- [ ] Proceed to Batch 3: berachain, zksync, worldchain (sequential)
