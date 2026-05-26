# Dim tables — worldchain

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for worldchain.

**Status:** v1 (legacy authority) no-op as of 2026-05-26 via `/expand-stablecoin-universe worldchain`. Worldchain has `is_stablecoin_supported=TRUE` in `chains_seed.csv`, but **no legacy stablecoin universe exists for this chain** — neither dim authority nor consumer models. Forward phases required to bootstrap coverage.

---

## Empirical state at sweep time

The table below separates **legacy authority** surfaces (read-only sources the skill discovers proposed rows from) from **nextgen targets** (append-only write destinations the skill stages deltas into, read in Phase 1 only as a dedup baseline). v1 of `/expand-stablecoin-universe` produces a row IFF a legacy-authority surface carries it and the nextgen target does not already.

### Legacy authority surfaces (read for discovery)

| Surface | Layer | Status | Notes |
|---|---|---|---|
| `PC_DBT_DB.PROD.FACT_WORLDCHAIN_STABLECOIN_CONTRACTS` | legacy / Snowflake dim | **does not exist** | Probed via `INFORMATION_SCHEMA.TABLES`, 0 rows returned. |
| `PC_DBT_DB.PROD.FACT_WORLDCHAIN_STABLECOIN_PREMINT_ADDRESSES` | legacy / Snowflake dim | **does not exist** | — |
| `PC_DBT_DB.PROD.FACT_WORLDCHAIN_STABLECOIN_BRIDGE_ADDRESSES` | legacy / Snowflake dim | **does not exist** | — |
| `models/staging/worldchain/fact_worldchain_stablecoin_*.sql` | legacy / dbt staging model | **does not exist** | Worldchain's legacy staging dir holds only bridge / events / transactions / DEX models — no stablecoin staging models were authored. These are the dbt sources that would define the three Snowflake tables above. |
| `models/projects/worldchain/core/ez_worldchain_stablecoin_metrics_by_address_with_labels.sql` | legacy / chain-bound macro consumer | **does not exist** | Without this consumer there is no chain-scoped compile target for Phase 3 semantic scan. |
| `macros/stablecoins/*.sql` chain-branches | legacy / shared macros | **`worldchain` not in any chain-list branch** | Verified across `agg_chain_stablecoin_transfers.sql`, `stablecoin_metrics_automatic_labels.sql`, `stablecoin_balances.sql`, `stablecoin_metrics_artemis.sql`, `stablecoin_metrics_by_currency.sql`. No inline literals reference worldchain. |

### Nextgen target seeds (read for dedup baseline; write target for deltas)

| Surface | Layer | Pre-sweep row count for `chain='worldchain'` | Notes |
|---|---|---:|---|
| `nextgen_dbt/.../protocol_contracts_seed.csv` | nextgen / append-only seed | **0** | No stablecoin tokens, treasury, bridge, premint, or PSM entries. Write target — Phase 1 only reads this for dedup; Phase 5 appends new rows here. **Empty pre-sweep state means there is nothing to dedup against, NOT that legacy authority is missing rows.** |
| `nextgen_dbt/.../protocol_contracts_token_relationships_seed.csv` | nextgen / append-only seed | **0** | No crosswalk rows. Same write-target framing as above. |

## What v1 of `/expand-stablecoin-universe` can do here

Nothing. v1 is *legacy-authority-only*: it translates rows from `FACT_<CHAIN>_STABLECOIN_PREMINT_ADDRESSES` / `_BRIDGE_ADDRESSES` / `_CONTRACTS` into the nextgen crosswalk. With no legacy authority to translate, there are 0 proposed rows.

## What forward phases need to do

To bootstrap worldchain stablecoin coverage from scratch, the following forward phases (tracked as out-of-scope follow-ups in the SKILL.md "Future phases" section) are the path forward:

1. **Web research validation** — issuer transparency docs (Circle for native USDC if deployed, Tether, Worldcoin Foundation if any chain-native stablecoin exists). Identify which stablecoin contracts are actually deployed on chain_id 480. Filed as [#5155](https://github.com/Artemis-xyz/dbt/issues/5155).
2. **On-chain top-holder analysis** — once `fact_evm_address_balances` is producing for worldchain, sweep top N holders per identified stablecoin contract to surface treasury / bridge custody addresses not in any legacy authority. Filed as [#5154](https://github.com/Artemis-xyz/dbt/issues/5154).
3. **Bridge protocol enumeration** — worldchain is an OP-stack L2; sweep canonical OP Stack bridge deployments (L1↔L2 native bridge at the Ethereum side) + third-party bridges (LayerZero, Wormhole, Axelar, Across) for USDC/USDT custody contracts targeting chain_id 480. Filed as [#5156](https://github.com/Artemis-xyz/dbt/issues/5156).

Without these, the chain will have `is_stablecoin_supported=TRUE` but emit no stablecoin metrics — the gold-layer views downstream of `protocol_contracts` will be empty for this chain.

### Pre-discovered seeds for forward-phase work

The skill's re-sweep surfaced these worldchain-relevant addresses **outside the legacy stablecoin dim authority**. They are *not* v1-actionable (no `_premint_addresses` / `_bridge_addresses` dim to translate from, no chain-scoped consumer model to compile) — but they are useful starting points for the forward-phase issues above:

| Address | Role | Source | Forward-phase issue |
|---|---|---|---|
| `0x09aea4b2242abC8bb4BB78D537A67a245A7bEC64` | Across V3 SpokePool on worldchain — bridge custody contract that locks tokens during cross-chain transit. Candidate `token_bridge_lock` row paired with the worldchain canonical USDC contract address once it is identified. | [`../../../../models/staging/across/fact_across_v3_fundsdeposited.sql:20`](../../../../models/staging/across/fact_across_v3_fundsdeposited.sql) + [`fact_across_v3_filledrelay.sql:20`](../../../../models/staging/across/fact_across_v3_filledrelay.sql) | #5156 (bridge protocol enumeration) |
| `0xb1E80387EbE53Ff75a89736097D34dC8D9E9045B` | vaults.fyi-tracked **USDC yield vault** on worldchain. **NOT a stablecoin contract itself** — confirms USDC is deployed on worldchain (so its canonical contract address is the next thing to identify), and is a holder candidate for top-holder concentration analysis. | [`../../../../seeds/stablecoin_yields/vaults_fyi_stablecoin_pool_ids.csv:19`](../../../../seeds/stablecoin_yields/vaults_fyi_stablecoin_pool_ids.csv) | #5154 (top-holder analysis), #5155 (issuer/web research) |
| `0x470458C91978D2d929704489Ad730DC3E3001113` | OP-stack native L1→L2 bridge (Ethereum-side `OptimismPortal` proxy for worldchain). Already used by legacy `fact_worldchain_l1_bridge_transfers.sql` / `fact_worldchain_bridge_transfers.sql` for bridge flow tracking. Candidate L1-side `token_bridge_lock` row for canonical-USDC bridged into worldchain. | [`../../../../models/staging/worldchain/fact_worldchain_l1_bridge_transfers.sql:9`](../../../../models/staging/worldchain/fact_worldchain_l1_bridge_transfers.sql) | #5156 (bridge protocol enumeration) |

## Chain metadata reference

Per `chains_seed.csv`:

| Field | Value |
|---|---|
| `chain` | `worldchain` |
| `vm_type` | `evm` |
| `chain_id_reference` | `480` |
| `chain_type` | `layer-2` |
| `tech_stack` | `op-stack` |
| `settlement_chain_id` | `1` (Ethereum) |
| `coingecko_id` | `ethereum` (native gas token = ETH) |
| `is_stablecoin_supported` | `TRUE` |
| `added_by` | `onchainlu` |
| `supply_start_date` | `2024-06-25` |

## Cross-references

- SKILL: [`.claude/skills/expand-stablecoin-universe/SKILL.md`](../../../../.claude/skills/expand-stablecoin-universe/SKILL.md)
- Unified design: [`../protocol_contracts_unified_design.md`](../protocol_contracts_unified_design.md)
- Scrubbed flavor (exclusion umbrella): [`../flavors/scrubbed.md`](../flavors/scrubbed.md)

## Re-entry instructions

Re-running `/expand-stablecoin-universe worldchain` is idempotent and cheap. It will continue to no-op until one of the following is true:

- A legacy authority table is added for worldchain (highly unlikely — legacy is being deprecated, not extended), OR
- Forward-phase work lands rows for worldchain in `protocol_contracts_seed.csv` and/or `protocol_contracts_token_relationships_seed.csv`. Subsequent skill runs will treat that state as the new baseline and only propose deltas from there.

Last verified: 2026-05-26.
