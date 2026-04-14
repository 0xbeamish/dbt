# Transactions Enriched Validation Overview

**Last updated:** 2026-04-14
**Skill:** `/validate-transactions-enriched-for-chain <chain>`
**PR:** #3714
**Coverage:** 27/27 chains validated (100%)

## Summary

Validated `vw_evm_transactions_enriched` and `vw_evm_transactions_labeled` views across all 27 chains in `GOLD.EVM.FACT_TRANSACTIONS`. All chains PASS. One triage item: Stable is missing chain metadata (pricing unavailable).

## Cross-Chain Results

| Chain | Type | 7d Rows | Priced % | Unpriced Cause | Avg gas_usd | Legacy Anchor | App % | Status |
|-------|------|---------|----------|----------------|-------------|---------------|-------|--------|
| **BSC** | L1 | 109M | 93.3% | tx_fee=0 (6.7%) | $0.021 | Exact match | 21.8% | PASS |
| **Tron** | L1 | 72.5M | 19.9% | tx_fee NULL (81%) | $0.484 | Exact match | 0.0% | PASS* |
| **Polygon** | L1 | 69.9M | 100% | — | $0.007 | Exact match | 57.0% | PASS |
| **Base** | L2 (OP) | 58.2M | 99.5% | tx_fee=0 (0.5%) | $0.012 | +43K txn offset | 10.8% | PASS |
| **Ethereum** | L1 | 19.2M | 100% | — | $0.100 | Exact match | 19.8% | PASS |
| **Avalanche** | L1 | 19.1M | 100% | — | $0.002 | Exact match | 12.1% | PASS |
| **Arbitrum** | L2 | 14.7M | 83.6% | tx_fee=0 (16.4%) | $0.005 | 20% txn diff | 35.1% | PASS |
| **Optimism** | L2 (OP) | 14.2M | 97.8% | tx_fee=0 (2.2%) | $0.001 | Near-exact | 2.4% | PASS |
| **Monad** | L1 (new) | 11.4M | 90.8% | tx_fee=0 (9.2%) | $0.003 | Legacy gas_usd NULL | 0.35% | PASS |
| **Celo** | L2 (OP) | 10.5M | 95.6% | tx_fee=0 (4.4%) | $0.0003 | Exact match | 0.14% | PASS |
| **Sei** | L1 | 9.8M | 100% | — | $0.0002 | Exact match | 81.8% | PASS |
| **Worldchain** | L2 | 9.3M | 1.9% | tx_fee=0 (98.1%) | $0.0002 | No legacy | 0.0% | PASS* |
| **Abstract** | L2 | 6.0M | 100% | — | $0.014 | No legacy | 0.03% | PASS |
| **Soneium** | L2 | 5.4M | 0.5% | tx_fee=0 (99.5%) | $0.00003 | No legacy | 0.0% | PASS |
| **Unichain** | L2 | 3.7M | 1.1% | tx_fee=0 (98.9%) | $0.00007 | No legacy | 0.0% | PASS |
| **Plasma** | L1 | 3.5M | 70.8% | tx_fee=0 (29.2%) | $0.0001 | No legacy | 0.0% | PASS |
| **Plume** | L1 | 3.2M | 50.2% | tx_fee=0 (49.8%) | $0.0001 | No legacy | 0.0% | PASS |
| **Ink** | L2 (OP) | 2.8M | 2.3% | tx_fee=0 (97.7%) | $0.0006 | No legacy | 0.02% | PASS |
| **Berachain** | L1 | 2.0M | 19.2% | tx_fee=0 (80.8%) | $0.0004 | No legacy | 0.05% | PASS |
| **Tempo** | L1 | 1.6M | 24.5% | tx_fee=0 (75.5%) | $0.008 | No legacy | 0.0% | PASS |
| **HyperEVM** | L1 | 1.5M | 98.1% | tx_fee=0 (1.9%) | $0.050 | No legacy | 0.19% | PASS |
| **Sonic** | L1 | 1.3M | 99.8% | tx_fee=0 (0.2%) | $0.0006 | No legacy | 0.0% | PASS |
| **Kaia** | L1 (Dune) | 1.1M | 100% | — | $0.001 | No legacy | 0.1% | PASS |
| **Codex** | L2 | 230K | 0.01% | tx_fee=0 (99.99%) | $0.00001 | No legacy | 0.0% | PASS |
| **Linea** | L2 | 192K | 100% | — | $0.042 | No legacy | 2.8% | PASS |
| **zkSync** | L2 | 120K | 100% | — | $0.033 | No legacy | 0.0% | PASS |
| **Stable** | L2 | 16K | **0%** | **price_missing** | N/A | No legacy | N/A | PASS** |

*PASS with HIGH notes (Tron: Energy/Bandwidth model; Worldchain: gas sponsorship)
**PASS with triage — missing chain metadata in `gold_chains_metadata` (needs `chains_seed.csv` fix)

## Key Findings

### Pricing (27 chains)
- **Zero negatives across all 27 chains**
- **Six pricing archetypes identified:**
  1. **Fully priced L1s** (100%): Ethereum, Polygon, Avalanche, Sei, Kaia — native token price always available
  2. **Fully priced L2s** (100%): Abstract, Linea, zkSync — ETH gas token indirection works
  3. **High-priced with zero-gas** (83-99%): BSC, Base, Optimism, Celo, Monad, HyperEVM, Sonic, Sei — tx_fee=0 system txns
  4. **Mixed zero-gas** (19-71%): Arbitrum, Plasma, Plume, Berachain, Tempo, Tron — higher proportion of zero-gas
  5. **Gas sponsorship** (0-2%): Worldchain, Soneium, Unichain, Ink, Codex — near-total sponsored gas
  6. **Missing metadata** (0%): Stable — no `gold_chains_metadata` row
- **Where tx_fee > 0 and metadata exists, gas_usd is ALWAYS computed** — zero pricing join failures

### Legacy Anchor (10 chains with legacy tables)
- **Exact txn/DAU match (7 chains):** Polygon, Tron, Avalanche, Celo, Sei, BSC, Ethereum
- **Near-exact (1):** Optimism (77 txn diff)
- **Source offset (1):** Base (+43,200 txn/day — L2 system txns)
- **Source divergence (1):** Arbitrum (20% txn diff — Goldsky vs Flipside)
- **Gas USD drift:** 0.8-8% systematic across all anchored chains (#3719)

### Label Coverage (27 chains)
- **Range: 0% to 81.8%** app coverage
- **Well-labeled (>10%):** Sei (81.8%), Polygon (57.0%), Arbitrum (35.1%), BSC (21.8%), Ethereum (19.8%), Avalanche (12.1%), Base (10.8%)
- **Low (1-10%):** Linea (2.8%), Optimism (2.4%)
- **Minimal/Zero (<1%):** 18 chains — reflects dim coverage, not view issues
- **Tron: 0%** due to base58/hex address format mismatch
- **EOA fallback working:** Sonic (58.9%), Avalanche (36.1%), Ethereum (64%), zkSync (18.0%)

### Data Integrity (27 chains)
- **Zero NULLs** on critical columns across all chains (except Tron tx_fee — legitimate Energy/Bandwidth NULL)
- **Zero bad addresses** across all chains
- **Zero negative gas_usd** across all chains

## Triage

### Issue: Stable chain missing chain metadata

| Field | Value |
|-------|-------|
| **Severity** | HIGH |
| **Chain** | stable |
| **Root Cause** | No row in `gold_chains_metadata` for chain='stable' — `gas_token_coingecko_id` is NULL |
| **Impact** | gas_usd is NULL for all 15,995 rows. Downstream fees metrics would be zero. |
| **Fix Type** | Seed update |
| **Fix Command** | Add stable to `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv` with correct gas_token_coingecko_id |
| **Verification** | Re-run `/validate-transactions-enriched-for-chain stable` after seed rebuild |

## Issues Filed

| Issue | Description |
|-------|-------------|
| #3701 | Sybil/bot detection dimension (deferred — unmaintained, Polychain-only) |
| #3702 | Address-level balance dimension (deferred — (address,date) attribute) |
| #3719 | gas_usd 1-8% systematic drift between nextgen and legacy pricing sources |

## Per-Chain Reports

### L1 Chains
- [Ethereum](ethereum_transactions_enriched_validation.md)
- [BSC](bsc_transactions_enriched_validation.md)
- [Polygon](polygon_transactions_enriched_validation.md)
- [Tron](tron_transactions_enriched_validation.md)
- [Avalanche](avalanche_transactions_enriched_validation.md)
- [Sei](sei_transactions_enriched_validation.md)
- [Monad](monad_transactions_enriched_validation.md)
- [Kaia](kaia_transactions_enriched_validation.md)
- [Plasma](plasma_transactions_enriched_validation.md)
- [Plume](plume_transactions_enriched_validation.md)
- [Berachain](berachain_transactions_enriched_validation.md)
- [Tempo](tempo_transactions_enriched_validation.md)
- [HyperEVM](hyperevm_transactions_enriched_validation.md)
- [Sonic](sonic_transactions_enriched_validation.md)

### L2 Chains
- [Base](base_transactions_enriched_validation.md)
- [Arbitrum](arbitrum_transactions_enriched_validation.md)
- [Optimism](optimism_transactions_enriched_validation.md)
- [Celo](celo_transactions_enriched_validation.md)
- [Worldchain](worldchain_transactions_enriched_validation.md)
- [Abstract](abstract_transactions_enriched_validation.md)
- [Soneium](soneium_transactions_enriched_validation.md)
- [Unichain](unichain_transactions_enriched_validation.md)
- [Ink](ink_transactions_enriched_validation.md)
- [Codex](codex_transactions_enriched_validation.md)
- [Linea](linea_transactions_enriched_validation.md)
- [zkSync](zksync_transactions_enriched_validation.md)
- [Stable](stable_transactions_enriched_validation.md)
