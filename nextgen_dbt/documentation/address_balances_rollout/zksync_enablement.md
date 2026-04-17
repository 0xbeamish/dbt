# Address Balances Enablement: zksync

**Date:** 2026-04-16
**Operator:** Claude Code

## Preflight

| Metric | Value |
|--------|-------|
| Token transfers | 2,166,153,035 rows |
| Date range | 2023-02-15 to 2026-04-14 (1,154 days) |
| Warehouse | default (per model config) |

Longest history in the rollout after ethereum — 3+ years of zkSync Era data.

## Run Results

Ran as part of Batch 3 with berachain + worldchain + zksync in a single dbt invocation.

| Metric | Value |
|--------|-------|
| Batch wall time | 957.2s (16.0 min) for all 3 chains combined |

## Per-Chain Details

| Metric | Value |
|--------|-------|
| Balance rows | 297,946,591 |
| Unique addresses | 12,269,294 |
| Unique contracts | 145,378 |
| Active dates | 1,155 (matches token_transfers exactly) |
| Compression ratio | 7.27:1 (transfers → balances) |

Highest compression ratio in Batch 3 (7.27:1 vs worldchain's 2.73:1 and berachain's 1.76:1). zkSync Era's mature user base has a higher proportion of repeat address/contract pairs.

## zkSync Architectural Note

The `0x000000000000000000000000000000000000800a` system contract (L2 BaseToken — native ETH proxy) represents ~33% of total rows and accounts for 99.6% of the chain's negative-balance rows. This is expected behavior on zkStack chains — native ETH flows emit ERC-20-style events through this system contract, and some system-level operations (fees, refunds) produce apparent imbalances at the address level.

## Next Steps

- [x] Run `/validate-address-balances-for-chain zksync` (see `zksync_validation.md`)
