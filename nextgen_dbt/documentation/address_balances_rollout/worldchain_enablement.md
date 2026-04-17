# Address Balances Enablement: worldchain

**Date:** 2026-04-16
**Operator:** Claude Code

## Preflight

| Metric | Value |
|--------|-------|
| Token transfers | 2,197,971,590 rows |
| Date range | 2024-07-24 to 2026-04-16 (631 days) |
| Warehouse | default (per model config) |

## Run Results

Ran as part of Batch 3 with berachain + worldchain + zksync in a single dbt invocation.

| Metric | Value |
|--------|-------|
| Batch wall time | 957.2s (16.0 min) for all 3 chains combined |

## Per-Chain Details

| Metric | Value |
|--------|-------|
| Balance rows | 804,097,514 |
| Unique addresses | 196,558,270 |
| Unique contracts | 241,217 |
| Active dates | 615 (matches token_transfers exactly) |
| Compression ratio | 2.73:1 (transfers → balances) |

Tight compression — World ID wallet activity drives high address diversity but also many one-time positions, unlike the deep-pool DeFi patterns seen on arbitrum/optimism.

## Next Steps

- [x] Run `/validate-address-balances-for-chain worldchain` (see `worldchain_validation.md`)
