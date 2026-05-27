# Dim tables — gnosis

**Purpose:** legacy stablecoin contracts dim-table file references + per-contract breakdown for gnosis.

**Status:** v1 (legacy authority) initial fill via `/expand-stablecoin-universe gnosis` on 2026-05-25 — 3 stablecoin token rows added (DAI / USDT / USDC bridged variants) from `FACT_GNOSIS_STABLECOIN_CONTRACTS`. No premint / bridge / emitted-data tables exist for gnosis, and no per-chain stablecoin consumer model has been authored — Lens 1 macro coverage absent, downstream legacy metrics empty.

---

## Empirical state at sweep time

The table below separates **legacy authority** surfaces (read-only sources the skill discovers proposed rows from) from **nextgen targets** (append-only write destinations the skill stages deltas into, read in Phase 1 only as a dedup baseline).

### Legacy authority surfaces (read for discovery)

| Surface | Layer | Status | Notes |
|---|---|---|---|
| `PC_DBT_DB.PROD.FACT_GNOSIS_STABLECOIN_CONTRACTS` | legacy / Snowflake dim | **exists** | 3 rows: DAI / USDT / USDC bridged variants on gnosis. Source of Phase 2 universe-anchor proposals. |
| `PC_DBT_DB.PROD.FACT_GNOSIS_STABLECOIN_PREMINT_ADDRESSES` | legacy / Snowflake dim | **does not exist** | gnosis is NOT in the §2 canonical premint chain set (aptos/avalanche/celo/ethereum/kaia/katana/near/polygon/sei/solana/sui/tempo/ton/tron). No `token_issuer_held` crosswalk rows to translate from legacy authority. |
| `PC_DBT_DB.PROD.FACT_GNOSIS_STABLECOIN_BRIDGE_ADDRESSES` | legacy / Snowflake dim | **does not exist** | gnosis is NOT in the §2 canonical bridge chain set (arbitrum/ethereum/tron). No `token_bridge_lock` crosswalk rows to translate from legacy authority. |
| `PC_DBT_DB.PROD.FACT_GNOSIS_STABLECOIN_BALANCES` / `_TRANSFERS` / `_P2P_STABLECOIN_TRANSFERS` / `_METRICS_ALL` / `_METRICS_ARTEMIS` / `_METRICS_P2P` | legacy / Snowflake fact (emitted data) | **none exist** | gnosis has no per-chain emitted-data tables. Phase 1.6 cross-check has no per-chain arms to sweep. |
| `PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS` filtered `chain='gnosis'` | legacy / cross-chain agg | **0 rows in trailing 60-day window** | gnosis is not enrolled in the cross-chain stablecoin agg pipeline. Phase 1.6 returns 0 emitted-data findings; nothing to flag as MISSING_FROM_LEGACY_META. |
| `models/staging/gnosis/fact_gnosis_stablecoin_*.sql` | legacy / dbt staging model | **does not exist** | gnosis staging holds only generic-chain models (`fact_gnosis_blocks`, `fact_gnosis_daa_txns_gas_gas_usd`, `fact_gnosis_daily_dex_volumes`, `fact_gnosis_hourly_prices`, `fact_gnosis_rolling_active_addresses`). The three Snowflake tables that *would* source the universe anchor are absent at the dbt-model layer — `FACT_GNOSIS_STABLECOIN_CONTRACTS` lives in Snowflake but has no dbt model of record in this repo. |
| `models/projects/gnosis/core/ez_gnosis_stablecoin_metrics_by_address_with_labels.sql` | legacy / chain-bound macro consumer | **does not exist** | Without this consumer there is no chain-scoped compile target for Phase 3 semantic scan. Only `ez_gnosis_metrics.sql` is authored under `models/projects/gnosis/core/`. |
| `macros/stablecoins/agg_chain_stablecoin_transfers.sql:441` | legacy / shared macro chain-branch | **dead branch** | `{% elif chain == 'gnosis' %}` references `{{ source('GNOSIS_FLIPSIDE_OSS', 'ez_decoded_event_logs') }}` and the join target `fact_{{ chain }}_stablecoin_contracts` — but `fact_gnosis_stablecoin_contracts.sql` does not exist in `models/staging/gnosis/`, so the branch never compiles into a real materialization. Structurally dead code on the legacy side. |
| Other `macros/stablecoins/*.sql` chain-branches | legacy / shared macros | **`gnosis` absent from every other branch** | Verified across `stablecoin_metrics_automatic_labels.sql`, `stablecoin_balances.sql`, `stablecoin_fees.sql`, `p2p_stablecoin_transfers.sql`, `genesis_stablecoin_balances.sql`, and the `standard_8d737a18` namespace. No inline literals reference gnosis. |

### Nextgen target seeds (read for dedup baseline; write target for deltas)

| Surface | Layer | Pre-sweep row count for `chain='gnosis'` | Post-sweep row count | Notes |
|---|---|---:|---:|---|
| `nextgen_dbt/.../protocol_contracts_seed.csv` | nextgen / append-only seed | 7 (6 active + 1 deprecated) | 10 (9 active + 1 deprecated) | Pre-sweep rows: monerium EURe V1 (deprecated) + V2, monerium GBPe, gnosis_pay aggregator + sales treasury, spark_fi pool + oracle. Skill appended 3 token rows (DAI / USDT / USDC) from legacy universe anchor. |
| `nextgen_dbt/.../protocol_contracts_token_relationships_seed.csv` | nextgen / append-only seed | 0 | 0 | No crosswalk rows pre-sweep; no premint/bridge authority to translate, so no crosswalk rows added either. |

## Per-stablecoin breakdown

| Contract address | Symbol | Token name | Decimals | Coingecko ID | Issuer / protocol_code | Description | Notes |
|---|---|---|---:|---|---|---|---|
| `0xe91d153e0b41518a2ce8dd3d7944fa863463a97d` | DAI | (legacy table has empty `name`) | 18 | `dai` | `dai` (resolution ladder step 2 — inherited from `dai` protocol in `protocols_seed.csv`) | DAI stablecoin contract on gnosis (bridged from Ethereum DAI via the Gnosis omnibridge) | Canonical DAI on gnosis; the bridged custody/lock address (the Ethereum-side L1 omnibridge) is NOT carried in gnosis legacy authority — its enumeration is a forward-phase concern (#5156). |
| `0x4ecaba5870353805a9f068101a40e0f32ed605c6` | USDT | (legacy table has empty `name`) | 6 | `tether` | `tether` (resolution ladder step 2 — inherited from `tether` protocol) | USDT stablecoin contract on gnosis (bridged from Ethereum USDT via the Gnosis omnibridge) | Cross-chain Tether Treasury address `0x5754284f345afc66a98fbb0a0afe71e0f007b949` (on celo / kaia / avalanche) is NOT present in the nextgen seed for gnosis — gnosis lacks a `_premint_addresses` legacy table to bring it in via Phase 2. Forward-phase #5155 (issuer transparency) is the path to confirm if any treasury concentration exists for gnosis USDT. |
| `0xddafbb505ad214d7b80b1f830fccc89b60fb7a83` | USDC | (legacy table has empty `name`) | 6 | `usd-coin` | `circle` (resolution ladder step 2 — inherited from `circle` protocol) | USDC stablecoin contract on gnosis (bridged from Ethereum USDC via the Gnosis omnibridge) | Same bridge-custody framing as DAI/USDT — the Ethereum-side L1 lock contract is unknown to legacy gnosis authority. |

The pre-existing nextgen rows on gnosis carry **non-USD-pegged native stablecoins** (Monerium EURe in EUR, GBPe in GBP) that are NOT in the legacy `FACT_GNOSIS_STABLECOIN_CONTRACTS` table — these were added to nextgen via an earlier `gnosis_migration` source independent of the legacy universe-anchor sweep. They remain canonical for the chain's analytics surface but are out of scope for this skill's v1 legacy-translation path.

`first_observed_date` / `last_observed_date` columns (per Query 6.5 of `references/legacy-source-queries.sql`) are **blank with a `(no legacy parity)` note** — the labels-enriched metrics table `PC_DBT_DB.RESULTS.EZ_METRICS_BY_DIMENSION.EZ_GNOSIS_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS` does not exist for gnosis (consistent with the absence of a per-chain consumer model).

## Snowflake source-of-truth query

```sql
SELECT LOWER(contract_address) AS contract_address,
       symbol,
       num_decimals,
       coingecko_id
FROM PC_DBT_DB.PROD.FACT_GNOSIS_STABLECOIN_CONTRACTS
ORDER BY symbol
LIMIT 10;
```

Returns 3 rows: DAI / USDC / USDT (see "Per-stablecoin breakdown" above).

## Macro coverage status (Lens 1) — gnosis absent from every active stablecoin macro chain-list

Phase 2.E sweep against `references/canonical-legacy-patterns.md` §6 chain-list constructs:

| File | Construct | Includes `gnosis`? |
|---|---|---|
| `macros/stablecoins/stablecoin_metrics_automatic_labels.sql:12` | `{% if chain in ('ethereum', 'tron') %}` | **NO** |
| `macros/stablecoins/stablecoin_metrics_automatic_labels.sql:31` | `{% elif chain in (...) %}` (10 chains: solana/celo/ton/sui/polygon/avalanche/aptos/kaia/katana/near) | **NO** |
| `macros/stablecoins/stablecoin_metrics_automatic_labels.sql:194` | `{% if chain not in (...) %}` (excludes solana/near/ton/sui/ripple/hyperevm/provenance) | implicit YES via the not-in inversion — but gnosis is unreachable because no consumer model invokes the macro |
| `macros/stablecoins/stablecoin_balances.sql:25` | `{% if chain in ('solana') %}` | **NO** |
| `macros/stablecoins/stablecoin_balances.sql:28` | `{% elif chain in (...) %}` (18 chains) | **NO** |
| `macros/stablecoins/stablecoin_balances.sql:39` | `{% if chain == 'ethereum' %}` | **NO** (chain-specific FIDD/USAT branch) |
| `macros/stablecoins/agg_chain_stablecoin_transfers.sql:441` | `{% elif chain == 'gnosis' %}` | **YES — dead branch** (references non-existent `fact_gnosis_stablecoin_contracts` model) |
| `macros/p2p/p2p_stablecoin_transfers.sql:9` | `{% if chain in (...) %}` | **NO** |
| `models/metrics/stablecoins/breakdowns/fact_stablecoin_mint_redemption_activity_symbol.sql:10` | Jinja-set `chain_list` (9 chains) | **NO** |
| `models/staging/{ethereum,arbitrum,base,optimism}/dim_<chain>_wallets_stablecoin_metrics.sql` | per-chain file existence | **NO** (no `dim_gnosis_wallets_stablecoin_metrics.sql` file) |

**Net interpretation:** gnosis carries an inert chain reference in `agg_chain_stablecoin_transfers.sql:441` but has zero downstream legacy stablecoin pipeline coverage. The chain has stablecoin universe authority in `FACT_GNOSIS_STABLECOIN_CONTRACTS` but no model-of-record at the dbt layer, no per-chain consumer to compile, no emitted-data tables, no entry in the cross-chain agg pipeline. Closing the **legacy** pipeline gap for gnosis would require authoring (1) a `fact_gnosis_stablecoin_contracts.sql` staging model, (2) `_balances` / `_transfers` / `_p2p_stablecoin_transfers` / `_metrics_*` siblings, (3) the `ez_gnosis_stablecoin_metrics_by_address_with_labels` consumer, AND (4) extending the chain-list branches in the labels / balances / p2p macros — **out of scope for this skill, which is a nextgen-side translation.** From the nextgen side, the universe-anchor rows added by this PR are sufficient for downstream nextgen models (`fact_evm_address_balances` etc.) to pick up gnosis stablecoin custody once those models materialize on the chain.

## Phase 1.5 hygiene audit — no findings

All 6 active pre-sweep rows have non-blank, non-`unknown` `protocol_code` values (`monerium`, `gnosis_pay`, `spark_fi`). Rule H1 had no candidate rows to inspect. No hygiene corrections staged.

## Phase 1.6 emitted-data coverage cross-check — no findings, no blocking

- No per-chain emitted-data tables exist for gnosis → 0 arms in the canonical `emitted-data-coverage-check.sql` Query A sweep.
- The cross-chain agg (`AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS`) has 0 rows for `chain='gnosis'` in the trailing 60-day window.
- **0 MISSING_FROM_LEGACY_META + MISSING_FROM_NEXTGEN_SEED rows** → no blocking finding, skill proceeded to Phase 5.
- **0 MISSING_FROM_LEGACY_META + in_nextgen_seed rows** → no legacy DAG anomalies (issue #5198 surface is empty for this chain).
- **0 ghost contracts** (no authority row claims emitted data exists when it doesn't).

## Cross-chain pattern note (informational)

The Tether Treasury address `0x5754284f345afc66a98fbb0a0afe71e0f007b949` is present as a `treasury` row on celo / kaia / avalanche / and others, paired with each chain's USDT contract. It is NOT staged on gnosis by this PR because gnosis has no `_premint_addresses` table to translate from — the legacy authority surface that would source it is absent. Closing this gap (if the address is in fact a USDT treasury custody on gnosis) is the job of forward phase #5155 (issuer transparency docs) or #5154 (top-holder analysis on `fact_evm_address_balances`).

## Chain metadata reference

Per `chains_seed.csv`:

| Field | Value |
|---|---|
| `chain` | `gnosis` |
| `vm_type` | `evm` |
| `chain_id_reference` | `100` |
| `native_token_symbol` | `XDAI` |
| `native_token_decimals` | `18` |
| `chain_type` | `layer-1` |
| `chain_category` | `smart-contracts` |
| `coingecko_id` | `xdai` |
| `display_name` | `Gnosis Chain` |
| `block_explorer_url` | `https://gnosisscan.io` |
| `is_stablecoin_supported` | `TRUE` |
| `is_active` | `TRUE` |
| `added_by` | `claude_migration` |
| `supply_start_date` | `2018-10-09` |

## Cross-references

- SKILL: [`.claude/skills/expand-stablecoin-universe/SKILL.md`](../../../../.claude/skills/expand-stablecoin-universe/SKILL.md)
- Unified design: [`../protocol_contracts_unified_design.md`](../protocol_contracts_unified_design.md)
- Scrubbed flavor (exclusion umbrella): [`../flavors/scrubbed.md`](../flavors/scrubbed.md)
- EVM pipeline hardening initiative: [`../../planning/2026-05-25-evm-pipeline-hardening-initiative.md`](../../planning/2026-05-25-evm-pipeline-hardening-initiative.md)

## Re-entry instructions

Re-running `/expand-stablecoin-universe gnosis` is idempotent and cheap. It will continue to be a no-op until one of the following is true:

- A legacy `_premint_addresses` or `_bridge_addresses` table is added for gnosis (highly unlikely — legacy is being deprecated, not extended), OR
- Forward-phase work surfaces additional rows for gnosis in `protocol_contracts_seed.csv` and/or `protocol_contracts_token_relationships_seed.csv`. Subsequent skill runs will treat that state as the new baseline and only propose deltas from there.

Last verified: 2026-05-25.
