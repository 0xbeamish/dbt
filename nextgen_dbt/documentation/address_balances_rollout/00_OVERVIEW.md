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
| plume | 2026-04-14 | 10.3M | [group1](group1_small_chains_enablement.md) | [PASS](plume_validation.md) | 83% decimals, 79% pricing, 5 stablecoins |
| monad | 2026-04-14 | 8.0M | [group1](group1_small_chains_enablement.md) | [PASS](monad_validation.md) | 56% decimals, 52% pricing, 5 stablecoins |
| linea | 2026-04-14 | 64.2M | [group1](group1_small_chains_enablement.md) | [PASS](linea_validation.md) | 76% decimals, 75% pricing, 6.3x compression |
| hyperevm | 2026-04-14 | 13.0M | [group1](group1_small_chains_enablement.md) | [PASS](hyperevm_validation.md) | 78% decimals (95.5% transfer-weighted), 76% pricing, 7 stablecoins |
| sei | 2026-04-14 | 24.5M | [group1](group1_small_chains_enablement.md) | [PASS (1 WARN)](sei_validation.md) | 75% decimals, 8.57% neg bal (junk tokens) |
| sonic | 2026-04-14 | 15.8M | [group1](group1_small_chains_enablement.md) | [PASS](sonic_validation.md) | 70% decimals, 70% pricing, supply matches |
| kaia | 2026-04-15 | 173.8M | [kaia_enablement.md](kaia_enablement.md) | [PASS](kaia_validation.md) | 48% transfer-weighted, 0.36% neg bal |
| celo | 2026-04-15 | 1.47B | [celo_enablement.md](celo_enablement.md) | [PASS](celo_validation.md) | 99.6% enrichment, 0.30% neg bal |
| tron | 2026-04-15 | 1.74B | [tron_enablement.md](tron_enablement.md) | [PASS (core)](tron_validation.md) | 0% enrichment (hex/base58 #3753) |
| avalanche | 2026-04-15 | 185.7M | [avalanche_enablement.md](avalanche_enablement.md) | [PASS](avalanche_validation.md) | 95.9% transfer-weighted, 2.84% neg bal |
| optimism | 2026-04-15 | 479.3M | [optimism_enablement.md](optimism_enablement.md) | [PASS (warn)](optimism_validation.md) | DAI neg supply (bridge burns), 95.6% transfer-weighted |
| arbitrum | 2026-04-15 | 497.2M | [arbitrum_enablement.md](arbitrum_enablement.md) | [PASS](arbitrum_validation.md) | 89% transfer-weighted, 4.15% neg bal |
| polygon | 2026-04-15 | 2.63B | [polygon_enablement.md](polygon_enablement.md) | [PASS (warn)](polygon_validation.md) | 5.5% neg bal, 90% transfer-weighted enrichment, merge not run |
| base | 2026-04-14 | 1.99B | -- | [PASS](base_validation.md) | 75% transfer-weighted, 1.72% neg bal (legacy 4.78%), 5 seed gaps |
| bsc | 2026-04-14 | 5.59B | -- | [PASS](bsc_validation.md) | 68% transfer-weighted, 7.85% neg bal (legacy 13.84%), 8 seed gaps |
| codex | 2026-04-16 | 1.98K | [group2](group2_small_chains_enablement.md) | [PASS](group2_small_chains_validation.md) | 37.6% decimals, 1.16% neg bal, 0 stablecoins configured |
| ink | 2026-04-16 | 4.40M | [group2](group2_small_chains_enablement.md) | [PASS](group2_small_chains_validation.md) | 64.7% decimals, 3.93% neg bal, 0 stablecoins configured |
| soneium | 2026-04-16 | 20.49M | [group2](group2_small_chains_enablement.md) | [PASS](group2_small_chains_validation.md) | 64.3% decimals, 2.85% neg bal, 0 stablecoins configured |
| stable | 2026-04-16 | 145K | [group2](group2_small_chains_enablement.md) | [PASS](group2_small_chains_validation.md) | 77.6% decimals, 1.84% neg bal, 0 stablecoins configured |
| unichain | 2026-04-16 | 14.01M | [group2](group2_small_chains_enablement.md) | [PASS](group2_small_chains_validation.md) | 46.7% decimals, 8.30% neg bal, 0 stablecoins configured |
| abstract | 2026-04-16 | 42.13M | [abstract_enablement.md](abstract_enablement.md) | [PASS (warn)](abstract_validation.md) | 16.0% decimals (junk-token tail), 0.78% neg bal (cleanest small-med), 0 stablecoins |
| berachain | 2026-04-16 | 886.00M | [berachain_enablement.md](berachain_enablement.md) | [PASS (warn)](berachain_validation.md) | 0.006% neg bal (cleanest in fleet), 0.1% decimals (junk-token tail), 2 stablecoins configured |
| worldchain | 2026-04-16 | 804.10M | [worldchain_enablement.md](worldchain_enablement.md) | [PASS](worldchain_validation.md) | 0.204% neg bal, 28.0% decimals, 0 stablecoins configured |
| zksync | 2026-04-16 | 297.95M | [zksync_enablement.md](zksync_enablement.md) | [PASS](zksync_validation.md) | 20.95% neg bal (99.6% from L2BaseToken 0x...800a — architectural); non-800a 0.155%; 41.0% decimals |

**All enabled chains:** All 27 active EVM chains enabled. Rollout complete.

**Excluded:** gnosis (not onboarded for events)

## Strategy Comparison Summary

**A/B test concluded 2026-04-15: delete+insert wins at all scales. Merge model disabled (`enabled=false`).**

| Scale | Balance Rows | d+i | merge | Verdict |
|-------|-------------|-----|-------|---------|
| Small (tempo) | 250K | ~equal | ~equal | Tie |
| Medium (kaia) | 173.8M | 90s | 163s | d+i 1.8x faster |
| Large (celo) | 1.47B | 540s | 781s | d+i 1.45x faster |
| Incremental (kaia, 3-day) | 35K | 16.8s | 11.9s | merge 1.4x faster (marginal) |

Cross-chain parity: 8/10 chains MATCH exactly. Plasma/tempo have minor date divergence (2 extra dates in d+i from incremental timing).

## Bug Fixes

| Issue | Fix | PR |
|-------|-----|-----|
| SUM overflow on junk token `amount_raw` > 10^38 | `AND amount_raw < 1e30` filter in source_transfers CTE (tightened from 1e36) | Applied 2026-04-15 |
| SUM overflow recurred after 27-chain universe filled (cumulative, not per-row — prior_balance creep on partitions already at 5-7e37) | Cast `flow_raw::float` at `transfer_flows` boundary; drop the `< 1e30` row filter; migrate `balance_raw`, `daily_*_raw` columns to FLOAT via manual CTAS swap of `GOLD.EVM.ADDRESS_BALANCES`. Per-row `amount_raw` in `fact_evm_token_transfers` stays `NUMBER(38,0)` — the cast is purely at the derived-aggregate layer. | Applied 2026-04-19 |

## Known Gaps

- **Enrichment coverage appears low by row count** (67-89%) but is **85-99% by transfer-weighted coverage** — the gap is junk/spam tokens with no CoinGecko listing. See Artemis-xyz/dbt#3746 for methodology improvement proposal.
- **No reserve addresses configured** for most chains — `is_reserve_for_this_token` flag requires `parent_contract_address` entries in protocol_contracts for treasury/bridge contracts.
- **Negative balances** (~0.006-20.95%) — expected EVM pattern from constructor-minted tokens sent without Transfer event from 0x0. Higher on chains with large DeFi/rebase ecosystems (BSC: 7.85%, Sei: 8.6%, Polygon: 5.5%). BSC nextgen (7.85%) is still 6pp better than legacy (13.84%).
- **zksync native ETH accounting** — zksync's 20.95% headline neg-balance is 99.6% driven by the `0x...800a` L2 BaseToken system contract (native ETH proxy). Non-800a neg-balance is 0.155%. This is a zkStack architectural pattern, not a pipeline issue. Consider excluding `0x...800a` from address-balance queries that aggregate across contracts on zkSync.
- **BSC enrichment overflow** — `VW_ADDRESS_BALANCES_ENRICHED` queries on BSC overflow Snowflake FIXED type on extreme junk token `balance_raw` values (>1e33). Filtering `ABS(balance_raw) < 1e30` is needed for aggregate queries.

## Seed Gaps Found During Rollout

| Chain | Token | Status | PR |
|-------|-------|--------|-----|
| plasma (+ 8 chains) | XAUT/XAUT0 (Tether Gold) | Added | #3678 |
| base | SBC, USD0, USD3, USDGLO, reUSD (5 stablecoins, <$1.4M combined) | Pending | -- |
| bsc | FDUSD, USYC, LISUSD, USDF, USDFALCON, TRYB, AEUR, XAUt (8 stablecoins, USYC $2.3B + $400M others) | Pending | -- |
| codex, ink, soneium, stable, unichain | Zero stablecoins configured in protocol_contracts — prioritize unichain/soneium USDC/USDT | Pending | -- |
| abstract | Zero protocol_contracts entries — USDC/USDT need seeds (material deployments on Abstract) | Pending | -- |
| worldchain | Zero protocol_contracts entries — USDC.e/WLD/WETH need seeds | Pending | -- |
| zksync | Zero protocol_contracts entries — USDC/USDT/DAI need seeds | Pending | -- |
| berachain | 6 entries, 2 stablecoins — lightly configured, expand USDC/USDT/HONEY coverage | Pending | -- |

## Rollout Timeline

1. 2026-04-09 — tempo (pilot)
2. 2026-04-10 — plasma
3. 2026-04-14 — group 1 (plume, monad, linea, hyperevm, sei, sonic) + base, bsc
4. 2026-04-15 — kaia, celo, tron, avalanche, optimism, arbitrum, polygon, ethereum
5. 2026-04-16 — **group 2** (codex, ink, soneium, stable, unichain) + **abstract** + **berachain, worldchain, zksync**

**Rollout complete.** All 27 active EVM chains are enabled for `fact_evm_address_balances`.

## Skills

- `/enable-address-balances-for-chain <chain>` — expand gate, run both models, A/B compare
- `/validate-address-balances-for-chain <chain>` — balance correctness, enrichment, legacy comparison
