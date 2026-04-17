# Address Balances Enablement: berachain

**Date:** 2026-04-16
**Operator:** Claude Code

## Preflight

| Metric | Value |
|--------|-------|
| Token transfers | 1,559,648,878 rows |
| Date range | 2025-01-20 to 2026-04-15 (450 days) |
| Warehouse | default (per model config) |

## Run Results

Ran as part of Batch 3 with berachain, worldchain, zksync in a single dbt invocation.

| Metric | Value |
|--------|-------|
| Batch wall time | 957.2s (16.0 min) for all 3 chains combined |
| Batch rows | 1,988,047,460 across berachain + worldchain + zksync |

## Per-Chain Details

| Metric | Value |
|--------|-------|
| Balance rows | 886,003,355 |
| Unique addresses | 224,732,966 |
| Unique contracts | 82,359 |
| Active dates | 430 (matches token_transfers exactly) |
| Compression ratio | 1.76:1 (transfers → balances) |

Very low compression — berachain has unusually high address churn per transfer, similar to worldchain's retail-heavy pattern.

## Next Steps

- [x] Run `/validate-address-balances-for-chain berachain` (see `berachain_validation.md`)
- [ ] All EVM chains enabled — rollout complete
