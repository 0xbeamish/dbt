# Canonical legacy stablecoin authority patterns

This file enumerates **every known legacy pattern that carries stablecoin universe membership, reserve-address authority, bridge-address authority, treasury / premint / peg-stability authority, or emitted-data signal** for a chain in the legacy dbt project.

**Two roles:**

1. **Prior for the Phase 0b semantic-discovery Agent.** The Agent is told "find these AND anything novel that fits the same semantic role." Patterns guide the Agent without bounding it.
2. **Fast-path probe surface for Phase 0a.** Deterministic `INFORMATION_SCHEMA` and filesystem checks that catch the common-case authority artifacts in milliseconds.

**Evolution policy.** When Phase 0b's Agent surfaces a novel pattern that recurs across chains, **promote it into this file**. The list is intentionally living — every novel-pattern promotion is a small, reviewable PR.

---

## 1. Universe-anchor tables (the stablecoin list itself)

Source for `protocol_contracts_seed.csv` rows with `contract_type='token'`, `asset_class='stablecoin'`. Almost every chain has exactly one; plume is the documented exception.

| FQN pattern | Coverage today | Notes |
|---|---|---|
| `PC_DBT_DB.PROD.FACT_<CHAIN>_STABLECOIN_CONTRACTS` | 27 of 28 active chains | Canonical pattern. Columns: `symbol, contract_address, num_decimals, coingecko_id, initial_supply`. |
| `PC_DBT_DB.PROD.FACT_<CHAIN>_STABLECOIN_ADDRESSES` | **plume only** | Plume variant. Same column shape; different name. Skill's Phase 0a MUST probe this in addition to `_CONTRACTS`. |

**Novel-pattern hint for 0b**: if the chain is not in the 27-chain canonical set and `_ADDRESSES` is also absent, look for `models/staging/<chain>/*stablecoin*.sql` files OR `models/metrics/stablecoins/contracts/fact_<chain>_stablecoin_contracts.sql` (blast lives there, currently `enabled=false`).

## 2. Reserve-address authority tables (relationship sources)

Source for `protocol_contracts_token_relationships_seed.csv` rows.

| FQN pattern | Maps to `relationship_type` | Coverage today |
|---|---|---|
| `PC_DBT_DB.PROD.FACT_<CHAIN>_STABLECOIN_PREMINT_ADDRESSES` | `token_issuer_held` | aptos, avalanche, celo, ethereum, kaia, katana, near, polygon, sei, solana, sui, tempo, ton, tron |
| `PC_DBT_DB.PROD.FACT_<CHAIN>_STABLECOIN_BRIDGE_ADDRESSES` | `token_bridge_lock` | arbitrum, ethereum, tron |

**Novel-pattern hint for 0b**: look for `fact_<chain>_stablecoin_<verb>_addresses` files in `models/staging/<chain>/` where `<verb>` is anything other than `premint` or `bridge` (e.g. `treasury`, `lock`, `vault`). Plume's `fact_plume_stablecoin_addresses.sql` is universe-anchor + reserve-address shape collapsed into one — it should map to **multiple** `relationship_type` outputs per row depending on which addresses are which.

**`standard_8d737a18` bridge aggregations are also reserve-address (`token_bridge_lock`) authority — Phase 0b must scan them; SKILL.md Phase 2.D'' source-parses and auto-stages them on the source chain's run.** Beyond the per-chain `_addresses` tables, bridge-lock custody lives in the `standard_8d737a18` namespace as cross-chain aggregations with inline address literals (these must be parsed from the model *source* — the materialized table drops `contract_address`, keeping the linked token only in the `WHERE` clause):
- `models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_binance_bridge_standard_8d737a18.sql` — the canonical-chain **lock** side of the Binance-peg bridge (Ethereum USDT held by `0x47ac0Fb4…`, Tron USDT held by `TT1Dye…`, each `destination_chain=bsc`). These are `(contract_type='bridge', relationship_type='token_bridge_lock')` keyed on the **source** chain (ethereum/tron), not the destination — so a `bsc` invocation correctly skips them; `ethereum`/`tron` invocations must capture them.
- `models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18[_silver].sql` — net-circulation / bridged-supply rollup in the same namespace.

These already reached the nextgen seeds via a separate `migrated_from_parent_column` path (the `parent_contract_address`/`destination_chain` columns), so this is not currently a data gap — but discovery must not *depend* on that parallel path. **Forward-phase boundary:** the *destination*-side authority for Binance-peg chains (the bsc address that mints/holds Binance-Peg USDT — a `token_wrap_mint`/treasury relationship) is absent from legacy entirely; closing it is the job of forward phases #5154 (on-chain top-holders) / #5155 (issuer transparency docs), not this skill's legacy translation.

## 3. Emitted-data tables (Phase 1.6 cross-check sources)

Per-chain emitted-data surface. Sweep these to detect contracts present in observed data but missing from both authority tables.

| FQN pattern | Notes |
|---|---|
| `PC_DBT_DB.PROD.FACT_<CHAIN>_STABLECOIN_BALANCES` | Daily balances per (date, contract_address, address). |
| `PC_DBT_DB.PROD.FACT_<CHAIN>_STABLECOIN_TRANSFERS` | Per-tx transfer events. |
| `PC_DBT_DB.PROD.FACT_<CHAIN>_P2P_STABLECOIN_TRANSFERS` | P2P-classified transfer subset. **Distinct from `_STABLECOIN_TRANSFERS`** — contracts present in P2P but absent from the broader transfer set DO exist. |
| `PC_DBT_DB.PROD.FACT_<CHAIN>_STABLECOIN_METRICS_ALL` | Daily metrics rollup. |
| `PC_DBT_DB.PROD.FACT_<CHAIN>_STABLECOIN_METRICS_ARTEMIS` | Artemis-classification metrics. |
| `PC_DBT_DB.PROD.FACT_<CHAIN>_STABLECOIN_METRICS_P2P` | P2P metrics rollup. |
| `PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS` | Cross-chain labels-enriched catalog. |
| `PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_METRICS` | Cross-chain agg, no labels. |

**Novel-pattern hint for 0b**: look for `fact_<chain>_stablecoin_<noun>` or `fact_<chain>_<noun>_stablecoin_<noun>` files in `models/staging/<chain>/` (e.g., plume's `fact_plume_stablecoin_supply_by_date_and_chain`, optimism's `fact_optimism_genesis_stablecoin_balances`, base's `fact_base_stablecoin_fees`, stellar's `fact_stellar_stablecoin_tvl`).

## 4. Authority-bearing macros (Phase 3 scan targets)

Macros that carry chain-specific authority through inline literals, chain-membership branches, or hardcoded addresses. **Phase 3 should compile the per-chain consumer model for each, then hand the compiled output to the Agent.**

| Macro path | Per-chain consumer (`<chain>` bound) | What it carries |
|---|---|---|
| `macros/stablecoins/stablecoin_metrics_automatic_labels.sql` | `models/projects/<chain>/core/ez_<chain>_stablecoin_metrics_by_address_with_labels.sql` | Inline (address, contract_address) literal pairs gating circulating-supply exemption (FDUSD case on ethereum/tron). |
| `macros/stablecoins/agg_chain_stablecoin_transfers.sql` | `models/staging/<chain>/fact_<chain>_stablecoin_transfers.sql` | Per-chain branches with chain-specific burn-address sentinels, source-table selection, mint/burn semantics. |
| `macros/stablecoins/stablecoin_balances.sql` | `models/staging/<chain>/fact_<chain>_stablecoin_balances.sql` | Per-chain branches with hardcoded ethereum addresses (FIDD, USAT) routed through a custom data source; chain-specific burn-address filters (tron, ton). |
| `macros/stablecoins/stablecoin_fees.sql` | `models/staging/<chain>/fact_<chain>_stablecoin_fees.sql` | Tx-fee aggregation; chain-specific tx-hash hashing branch (tron). Coverage today: base, ethereum, polygon, solana, tron. |
| `macros/stablecoins/genesis_stablecoin_balances.sql` | `models/staging/<chain>/fact_<chain>_genesis_stablecoin_balances.sql` | Per-token raw-source UNION shape (currently optimism only — DAI / USDC.e / USDT / sUSD). Each token reference is an inline literal. |
| `macros/p2p/p2p_stablecoin_transfers.sql` | `models/staging/<chain>/fact_<chain>_p2p_stablecoin_transfers.sql` | Per-chain burn-address sentinels, market-maker / cex classification join. Coverage today: 18+ chains. |
| `macros/rwa/stablecoin_balances_from_addresses.sql` | `models/staging/<chain>/fact_<chain>_stablecoin_balances.sql` (plume only) | Per-chain branches; references `fact_<chain>_stablecoin_addresses` (plume's universe-anchor pattern). |
| `macros/rwa/stablecoin_supply_by_date_and_chain.sql` | `models/staging/<chain>/fact_<chain>_stablecoin_supply_by_date_and_chain.sql` (plume only) | Lag-based net-flow computation. |
| `macros/standard_8d737a18/standard_8d737a18_stablecoin_balances.sql` | `models/staging/standard_8d737a18/fact_<chain>_stablecoin_balances_standard_8d737a18.sql` | Parallel namespace. Coverage today: aptos, celo, hyperevm, kaia, plasma, solana, ton. |
| `macros/standard_8d737a18/standard_8d737a18_stablecoin_transfers.sql` | `models/staging/standard_8d737a18/fact_<chain>_stablecoin_transfers_standard_8d737a18.sql` | Parallel namespace transfer shape. |

**Novel-pattern hint for 0b**: look in `macros/stablecoins/`, `macros/rwa/`, `macros/p2p/`, `macros/wallets/`, `macros/metrics/`, `macros/standardization/`, and any directory matching `macros/*` for files whose name contains `stablecoin`, whose body contains `chain in (` or `'{{ chain }}'`, or whose body references `fact_<chain>_stablecoin_*`. Each such macro may need a Phase 3 compile + scan if a per-chain consumer exists.

## 5. Authority-bearing directories (Phase 3 model-scan roots)

Where stablecoin-authoring models live. Phase 3.3's glob should walk each of these for chain-relevant files.

| Directory | Notes |
|---|---|
| `models/staging/<chain>/` | Canonical per-chain root. Always scan. |
| `models/staging/standard_8d737a18/` | Parallel namespace. Per-chain models follow `fact_<chain>_stablecoin_*_standard_8d737a18.sql` (re-standardizations of the canonical tables — non-additive to coverage). The namespace also holds cross-chain **bridge-lock** aggregations carrying reserve-address authority via inline literals — `agg_daily_stablecoin_breakdown_binance_bridge_standard_8d737a18.sql` and `agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18[_silver].sql` (see §2). |
| `models/metrics/stablecoins/contracts/` | Cross-cutting contract-authority models (blast). Today `enabled=false` but the precedent is live. |
| `models/metrics/stablecoins/transfers/` | Cross-cutting transfer-authority models (blast). |
| `models/common/` | Chain-agnostic stablecoin metadata view (`stablecoin_metadata.sql` reads from `STABLECOINS.stablecoin_metadata` source). |
| `models/projects/<chain>/core/` | Where `ez_<chain>_stablecoin_metrics_by_address_with_labels` lives. Phase 3.2 already compiles this. |

**Out-of-scope today (forward-phase boundaries):**
- `iceberg/models/stablecoins/` — parallel iceberg dbt project; aggregations only, no per-chain universe authority.
- `snowflake_closed_source/models/projects/squads/` — Squads partnership pipeline; `dim_squad_token_accounts` carries Squads-specific custody addresses but is closed-source.
- `snowflake_closed_source/seeds/stablecoin_metadata.csv` — closed-source symbol metadata; could refine `peg_currency` / `protocol_code` inferences in a future phase.

## 6. Chain-list literals to audit (Phase 2.E)

Macros that hardcode chain-membership in `{% if chain in (...) %}` branches. **Adding a new chain to nextgen doesn't auto-add it to these legacy lists** — the skill should report which lists do NOT include the target chain so the analyst can decide whether to extend a branch or write a new one.

| File | Construct | Chains present today |
|---|---|---|
| `macros/stablecoins/stablecoin_metrics_automatic_labels.sql:12` | `{% if chain in ('ethereum', 'tron') %}` | ethereum, tron |
| `macros/stablecoins/stablecoin_metrics_automatic_labels.sql:31` | `{% elif chain in (...) %}` | solana, celo, ton, sui, polygon, avalanche, aptos, kaia, katana, near |
| `macros/stablecoins/stablecoin_metrics_automatic_labels.sql:194` | `{% if chain not in (...) %}` | excludes: solana, near, ton, sui, ripple, hyperevm, provenance |
| `macros/stablecoins/stablecoin_balances.sql:25` | `{% if chain in ('solana') %}` | solana |
| `macros/stablecoins/stablecoin_balances.sql:28` | `{% elif chain in (...) %}` | celo, base, sonic, tron, kaia, aptos, ripple, stellar, sei, hyperevm, katana, linea, plasma, avalanche, near, monad, tempo, provenance |
| `macros/stablecoins/stablecoin_balances.sql:39` | `{% if chain == 'ethereum' %}` | ethereum (FIDD/USAT custom routing) |
| `macros/stablecoins/agg_chain_stablecoin_transfers.sql` | many `{% elif chain in (...) %}` branches | ripple, stellar, tron, ton, solana, celo+kaia+aptos+sei+katana+near, mantle+sonic+hyperevm+arbitrum+linea+plasma+monad+tempo, ethereum |
| `macros/p2p/p2p_stablecoin_transfers.sql:9` | `{% if chain in (...) %}` | solana, near, ton, ripple, hyperevm, provenance |
| `models/metrics/stablecoins/breakdowns/fact_stablecoin_mint_redemption_activity_symbol.sql:10` | Jinja-set `chain_list` | ethereum, base, tron, solana, polygon, bsc, mantle, katana, avalanche |
| `models/staging/{ethereum,arbitrum,base,optimism}/dim_<chain>_wallets_stablecoin_metrics.sql` | per-chain implementation (one file per supported chain; absence = not supported) | ethereum, arbitrum, base, optimism only |

The audit output is **informational**: "chain `<X>` is absent from N stablecoin macro branches. Decide whether each branch should be extended or whether a new branch is warranted."

## 7. Authority-bearing seeds

The nextgen seeds are the canonical write surface (`protocol_contracts_seed.csv`, `protocol_contracts_token_relationships_seed.csv`). Legacy has no per-chain CSV seeds for stablecoin universe authority — the universe lives in `models/staging/<chain>/fact_<chain>_stablecoin_contracts.sql` (or `_addresses.sql`) via inline `VALUES (...)`.

**Forward-phase candidate** (not v1): `snowflake_closed_source/seeds/stablecoin_metadata.csv` — closed-source `(NAME, SYMBOL, PEGTYPE, PEGMECHANISM)` rows. Could refine `peg_currency` inference (USD vs EUR vs algorithmic-stable) and `protocol_code` defaults. The skill does not read it in v1.

---

## How to keep this file accurate

1. **When Phase 0b's discovery Agent surfaces a `novel_pattern` finding**, the PR body's "Discovery report" section flags it. The reviewer decides whether to promote to this file.
2. **When a new chain onboarding adds an unusual file pattern**, the `onboard-nextgen-chain` orchestrator's Stage 2.5 invocation of this skill should catch it via the same 0b mechanism.
3. **When a legacy macro is refactored**, audit which `chain in (...)` branches changed and update §6.

This file is **not** the source of truth for the relationship-type vocabulary itself — that lives in `relationship-type-mapping.md`. This file is the source of truth for *where to look* for legacy authority.
