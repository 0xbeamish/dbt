# Nextgen data coverage gaps — premint + bridge rows

**Purpose:** quantify the row-level gap in `gold_protocol_contracts` for premint/bridge classifications. The schema supports these contract_types; the data doesn't populate them on EVM.

**Source:** Bolton Lens 2 — data coverage gap audit.

---

## Empirical row counts (`is_current=TRUE`)

Query (read-only Snowflake):

```sql
SELECT chain, COUNT(*) AS row_count
FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
WHERE contract_type='premint' AND is_current=TRUE
GROUP BY chain;
```

Result:

| Chain | premint rows |
|---|---:|
| solana | 16 |
| **(all other chains)** | **0** |

```sql
SELECT COUNT(*) AS bridge_rows, COUNT(DISTINCT chain) AS chains
FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
WHERE contract_type='bridge' AND is_current=TRUE;
```

Result:

| Total bridge rows | Distinct chains |
|---:|---:|
| 26 | 6 |

(Updated 2026-05-20: ethereum 16, arbitrum 3, avalanche 3, near 2, hyperevm 1, tron 1. Original 21/5 figures were a snapshot from earlier in the Phase 2 audit.)

## Headline

- **0 `contract_type='premint'` rows on EVM today.** All 16 premint rows in the entire dim are on Solana. (Note: the Phase 3 Option B anti-join treats `'treasury'` + the relationship crosswalk equivalently for EVM purposes — the 0 EVM premint count does not mean EVM has no exclusion coverage.)
- **26 bridge rows across 6 chains.** Coverage has expanded through Phase 2 and Phase 4 PRs but is still thinner than legacy's per-chain leaf dim tables.

## Why this matters

Legacy has per-chain `fact_<chain>_stablecoin_premint_addresses` + `fact_<chain>_stablecoin_bridge_addresses` dim tables consumed by `macros/stablecoins/stablecoin_metrics_automatic_labels.sql:12-39` and `macros/stablecoins/agg_chain_stablecoin_transfers.sql:379-425` to classify FROM=premint/bridge as mint and TO=premint/bridge as burn. Per the cross-chain empirical decomp:

| peg | premint addrs | bridge addrs | mean signed rel_diff | max abs |
|---|---:|---:|---:|---:|
| USDC_eth | 0 | 0 | +0.00% | 0.01% |
| DAI_eth | 0 | 0 | +0.00% | 0.01% |
| USDS_eth | 0 | 1 (no flow) | −0.00% | 0.00% |
| USDT_eth | 1 | 8 | +2.39% | +10.24% |
| crvUSD_eth | 15 | 0 | +4.30% | +76.04% |
| USDe_eth | 1 | 0 | +11.39% | +29.64% |

The drift is **structurally 1-to-1 with premint/bridge dim membership** on the legacy side. Nextgen's empty EVM premint surface means nextgen has no equivalent classification — labeled_transfer_type emits `contract_to_wallet` / `wallet_to_contract` for these flows instead of mint/burn, and the comparison view's `labeled_transfer_type NOT IN ('mint','burn')` filter retains them. Result: nextgen > legacy by the magnitude of the affected flow.

## Per-chain coverage matrix (nextgen vs legacy)

Combining nextgen's current state with the legacy-side inventory:

| Chain | Legacy premint dim rows | Legacy bridge dim rows | Nextgen `contract_type='premint'` rows | Nextgen `contract_type='bridge'` rows |
|---|---:|---:|---:|---:|
| ethereum | 17 | 9 | **0** | (some — count via separate query) |
| solana | 18 | — | 16 | — |
| tron | 1 | 1 | 0 | (some) |
| arbitrum | — | 1 | 0 | (some) |
| katana | 3 | — | 0 | — |
| sui | 2 | — | 0 | — |
| aptos | 1 | — | 0 | — |
| avalanche | 1 | — | 0 | — |
| celo | 1 | — | 0 | — |
| kaia | 1 | — | 0 | — |
| near | 1 | — | 0 | — |
| polygon | 1 | — | 0 | — |
| sei | 1 | — | 0 | — |
| ton | 1 | — | 0 | — |
| (8 other EVM chains: mantle, sonic, hyperevm, linea, plasma, monad, tempo + arbitrum's premint slot) | — | — | 0 | 0 |

**Material gap on EVM.** Ethereum specifically: legacy has 17+9=26 premint+bridge rows; nextgen has 0 premint rows.

## Cross-references

- Schema definition: [`schema.md`](schema.md)
- Specific misclassification (Ethena MintingV2): [`ethena_mintingv2_misclassification.md`](ethena_mintingv2_misclassification.md)
- Recommended fix: [`option_x_recommendation.md`](option_x_recommendation.md)
- Legacy dim-table file references per chain: [`../dim_tables_by_chain/`](../dim_tables_by_chain/)
- Empirical drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
