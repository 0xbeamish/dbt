# Address Balances Rollout

**Pipeline:** `fact_evm_token_transfers` -> `fact_evm_address_balances` (sparse) -> enrichment views
**PR:** #3674 (initial pipeline), #3678 (plasma + XAUT seeds)
**Start date:** 2026-04-09

## Architecture

Sparse daily grain: one row per (chain, date, address, contract_address) where transfers occurred. No forward-fill — downstream supply/TVL uses flow-based cumulative sum.

```
fact_evm_token_transfers (66B+ rows)
    |  unpivot -> daily flows -> running balance (window function)
fact_evm_address_balances (sparse, ~760M rows and growing)
    |  JOIN dims
vw_evm_address_balances_enriched (decimals, pricing, token identity, reserve flag)
vw_evm_address_balances_labeled (entity classification, is_wallet)
vw_evm_current_balances (latest balance per position)
```

**Two strategy variants under A/B test:**
- `fact_evm_address_balances` — delete+insert, unique_key=(chain, date)
- `fact_evm_address_balances_merge` — merge, unique_key=(chain, date, address, contract)

## Rollout Status

| Chain | Enabled | Rows | Enablement | Validation | Strategy Notes |
|-------|---------|------|------------|------------|----------------|
| tempo | 2026-04-09 | 183K | [tempo_enablement.md](tempo_enablement.md) | [tempo_validation.md](tempo_validation.md) | Both identical at small scale |
| plasma | 2026-04-10 | 760M | [plasma_enablement.md](plasma_enablement.md) | [plasma_validation.md](plasma_validation.md) | Merge 31% faster incremental, d+i 10% faster full backfill |

**Not yet enabled:** arbitrum, avalanche, base, berachain, bsc, celo, codex, ethereum, gnosis, hyperevm, ink, kaia, linea, monad, optimism, plume, polygon, sei, soneium, sonic, story, tron, unichain, worldchain, zksync

## Strategy Comparison Summary

| Scale | Full Backfill | Incremental | Recommendation |
|-------|--------------|-------------|----------------|
| Small (<1M rows) | No difference | No difference | Either |
| Medium (~760M rows) | delete+insert ~10% faster | merge ~31% faster | TBD — test at larger scale |
| Large (>5B rows) | Not yet tested | Not yet tested | Need ethereum or bsc data |

## Known Gaps

- **Enrichment coverage is low by row count** (~0.9% on plasma) — expected because CoinGecko metadata covers ~35-45 tokens out of 20K+ contracts per chain. Economically meaningful tokens (stablecoins, major DeFi) are covered.
- **No reserve addresses configured** for most chains — `is_reserve_for_this_token` flag requires `parent_contract_address` entries in protocol_contracts for treasury/bridge contracts.
- **Negative balances** (~0.02%) — expected EVM pattern from constructor-minted tokens sent without Transfer event from 0x0.

## Seed Gaps Found During Rollout

| Chain | Token | Status | PR |
|-------|-------|--------|-----|
| plasma (+ 8 chains) | XAUT/XAUT0 (Tether Gold) | Added | #3678 |

## Suggested Rollout Order

1. **Small chains first** (validated pattern): celo, kaia, ink, codex, soneium, worldchain
2. **Medium chains** (test strategy at scale): polygon, avalanche, arbitrum, optimism
3. **Large chains** (may need warehouse override): ethereum, bsc, base

## Skills

- `/enable-address-balances-for-chain <chain>` — expand gate, run both models, A/B compare
- `/validate-address-balances-for-chain <chain>` — balance correctness, enrichment, legacy comparison
