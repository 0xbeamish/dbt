# Labeling Pipeline v3: Evidence-Based Address Resolution via Foxxed

> **Status**: Draft — registry stripped to pure address universe (2026-03-26), booleans moved to evidence models
> **Branch**: `akhil/nextgen-labeling-pipeline`
> **Supersedes**: [labeling-pipeline-plan-v2.md](./labeling-pipeline-plan-v2.md)

---

## Architecture Overview

**Two dbt pipelines, one application.**

1. **Discovered Addresses** (dbt) — adds new addresses to the address universe
2. **Accumulated Evidence** (dbt) — discovery models + provider labels produce evidence rows
3. **Foxxed** (application) — reads evidence from Snowflake, resolves labels, writes back to `dim_addresses` in Snowflake

Foxxed operates **directly on Snowflake** — no S3 CSV export, no external stages, no cross-ETL. Foxxed's Postgres is only for internal operations (review queue state, UI sessions, user management). All label data lives in Snowflake.

```mermaid
flowchart TD
    subgraph SNOWFLAKE["Snowflake / dbt"]
        subgraph ON_CHAIN["On-Chain Data (GOLD.EVM)"]
            EVENTS["FACT_EVENTS\n(25 chains)"]
            TRACES["FACT_TRACES\n(ETH + Linea → expanding)"]
            TXS["FACT_TRANSACTIONS\n(26 chains)"]
        end

        subgraph DISCOVERY["CORE.DISCOVERY"]
            DISC_ADDR["<b>discovered_addresses</b>\n\nPure address registry:\naddress universe + source provenance"]
            ADDR_TYPES["fact_discovery_address_types\n(evidence: contract, token_contract,\nswap_venue from events+traces)"]
            DEPLOY_INFO["fact_discovery_deployment_info\n(evidence: deployed, factory,\ndelegatecall_initiator, self_destructed\nfrom traces)"]
            FACTORY["fact_discovery_factory_contracts\n(evidence: factory children\nvia factory_registry_seed)"]
            BRIDGE["fact_discovery_bridge_contracts\n(bridge_event_signatures_seed)"]
            API_DET["fact_discovery_meteora_lbpairs, etc.\n(landing zone tables)"]
        end

        subgraph PROVIDERS["Data Providers (RAW → GOLD)"]
            FLIP["Flipside\ndim_labels (9 chains)"]
            DUNE["Dune\ncontracts dataset"]
            SIGMA["Sigma\nscanner + user-submitted"]
            QN["Quicknode\n(TBD)"]
        end

        subgraph DIM["GOLD.ADDRESS_LABELS"]
            DIM_ADDR["<b>dim_addresses</b>\n\nFoxxed writes resolved labels here\ndirectly via Snowflake SQL"]

            subgraph CONSUMERS["Downstream"]
                TRANSFERS["Labeled transfers"]
                STABLECOIN["Stablecoin metrics"]
                DASHBOARDS["Dashboards / API"]
            end
        end
    end

    subgraph FOXXED["Foxxed (FastAPI + Postgres for internal ops)"]
        READ_EV["Reads evidence from\nCORE.DISCOVERY.*\nvia Snowflake SQL"]
        RESOLVE["Resolution:\nmatching, confidence scoring,\nhuman/AI/auto-approval"]
        WRITE_DIM["Writes resolved labels to\nGOLD.ADDRESS_LABELS.DIM_ADDRESSES\nvia Snowflake SQL"]

        READ_EV --> RESOLVE --> WRITE_DIM
    end

    %% On-chain → Discovered Addresses
    EVENTS --> DISC_ADDR
    TRACES --> DISC_ADDR
    TXS --> DISC_ADDR

    %% Evidence models read from GOLD.EVM directly (parallel with registry)
    EVENTS --> ADDR_TYPES
    TRACES --> ADDR_TYPES
    TRACES --> DEPLOY_INFO

    %% Foxxed reads evidence from Snowflake
    ADDR_TYPES -- "Snowflake SQL" --> READ_EV
    DEPLOY_INFO -- "Snowflake SQL" --> READ_EV
    FACTORY -- "Snowflake SQL" --> READ_EV
    BRIDGE -- "Snowflake SQL" --> READ_EV
    API_DET -- "Snowflake SQL" --> READ_EV
    FLIP -- "Snowflake SQL" --> READ_EV
    DUNE -- "Snowflake SQL" --> READ_EV
    SIGMA -- "Snowflake SQL" --> READ_EV
    QN -- "Snowflake SQL" --> READ_EV

    %% Foxxed writes labels to dim_addresses
    WRITE_DIM --> DIM_ADDR

    %% Consumers
    DIM_ADDR --> TRANSFERS
    DIM_ADDR --> STABLECOIN
    DIM_ADDR --> DASHBOARDS
```

---

## Schema & Database Architecture

Nextgendbt uses **database = processing layer** and **schema = domain**. The medallion databases are RAW/BRONZE/SILVER/GOLD for ingestion pipelines. **CORE** is the database for models that derive from GOLD — enriched/computed tables like `fact_evm_decoded_events`, `fact_evm_token_transfers`, and `agg_evm_address_balances` all live in CORE.

### Where each model lives in Snowflake

| Model | Database | Schema | FQN | Rationale |
|-------|----------|--------|-----|-----------|
| `discovered_addresses` | `CORE` | `DISCOVERY` | `CORE.DISCOVERY.DISCOVERED_ADDRESSES` | Mutable address registry (not an immutable fact). Anchor table for the discovery domain — lives alongside the discovery models that consume it. |
| `fact_discovery_factory_contracts` | `CORE` | `DISCOVERY` | `CORE.DISCOVERY.FACT_DISCOVERY_FACTORY_CONTRACTS` | Evidence-producing model. Same schema as its primary input (discovered_addresses). |
| `fact_discovery_token_interfaces` | `CORE` | `DISCOVERY` | `CORE.DISCOVERY.FACT_DISCOVERY_TOKEN_INTERFACES` | Same |
| `fact_discovery_bridge_contracts` | `CORE` | `DISCOVERY` | `CORE.DISCOVERY.FACT_DISCOVERY_BRIDGE_CONTRACTS` | Same |
| `fact_discovery_meteora_lbpairs` | `CORE` | `DISCOVERY` | `CORE.DISCOVERY.FACT_DISCOVERY_METEORA_LBPAIRS` | API-derived but same output schema, same consumer |
| `fact_discovery_maker_vault_joins` | `CORE` | `DISCOVERY` | `CORE.DISCOVERY.FACT_DISCOVERY_MAKER_VAULT_JOINS` | Custom but same output schema |
| `dim_addresses` | `GOLD` | `ADDRESS_LABELS` | `GOLD.ADDRESS_LABELS.DIM_ADDRESSES` | Published dimension. Foxxed writes resolved labels here directly via Snowflake SQL. Replaces existing `gold_address_labels`. |
| `factory_registry_seed` | `RAW` | `DISCOVERY` | `RAW.DISCOVERY.FACTORY_REGISTRY_SEED` | Seeds follow the same database/schema convention |
| `bridge_event_signatures_seed` | `RAW` | `DISCOVERY` | `RAW.DISCOVERY.BRIDGE_EVENT_SIGNATURES_SEED` | Same |

### Key schema decisions

1. **Discovered Addresses goes in `CORE.DISCOVERY`** — it's a mutable address registry (addresses added over time, booleans update as trace coverage expands, `is_active` changes with recency). It's not an immutable fact table. It's the anchor table for the discovery domain — living alongside the discovery models that consume it. File: `fact_evm_discovered_addresses.sql`, alias: `discovered_addresses` (no `EVM` repetition since the schema provides context — same convention as `CORE.EVM.DECODED_EVENTS` not `CORE.EVM.EVM_DECODED_EVENTS`).

2. **Discovery models share `CORE.DISCOVERY`** — evidence producers and their primary input (discovered_addresses) live in the same schema. Foxxed queries `CORE.DISCOVERY.*` to get everything it needs.

3. **dim_addresses in `GOLD.ADDRESS_LABELS`** — Foxxed writes resolved labels directly to this table via Snowflake SQL. No S3 export, no external stage, no staging model. Foxxed is a CRUD application pointing at `dim_addresses` with its own Postgres for internal operations.

4. **No RAW→BRONZE→SILVER for discovery models** — They're CORE-only. They read from CORE/GOLD tables and produce derived evidence directly. The medallion pattern is for ingestion pipelines with external raw sources.

5. **Existing `address_labels` RAW→SILVER pipeline is superseded** — The current `raw_address_labels` → `bronze_address_labels` → `silver_address_labels` → `gold_address_labels` pipeline handles resolution in dbt. In v3, resolution moves to Foxxed. Disable or remove the RAW/BRONZE/SILVER layers once v3 ships.

### Directory structure

```
nextgen_dbt/
├── models/
│   ├── core/
│   │   └── evm/
│   │       ├── fact_evm_decoded_events.sql                    # CORE.EVM (existing)
│   │       └── fact_evm_token_transfers.sql                   # CORE.EVM (existing)
│   ├── discovery/                                              # NEW top-level folder
│   │   ├── fact_evm_discovered_addresses.sql                  # CORE.DISCOVERY (pure registry)
│   │   ├── evm/
│   │   │   ├── fact_discovery_address_types.sql                # CORE.DISCOVERY (evidence: contract/token_contract/swap_venue)
│   │   │   ├── fact_discovery_deployment_info.sql              # CORE.DISCOVERY (evidence: deployed/factory/delegatecall_initiator/self_destructed)
│   │   │   ├── fact_discovery_factory_contracts.sql            # CORE.DISCOVERY (evidence: factory children)
│   │   │   ├── fact_discovery_token_interfaces.sql             # CORE.DISCOVERY
│   │   │   └── fact_discovery_bridge_contracts.sql             # CORE.DISCOVERY
│   │   ├── api/
│   │   │   ├── fact_discovery_meteora_lbpairs.sql              # CORE.DISCOVERY
│   │   │   ├── fact_discovery_sun_v3_pools.sql                 # CORE.DISCOVERY
│   │   │   └── fact_discovery_lista_cdp_vaults.sql             # CORE.DISCOVERY
│   │   └── custom/
│   │       └── fact_discovery_maker_vault_joins.sql            # CORE.DISCOVERY
│   └── dimensions/
│       └── address_labels/
│           ├── raw/    ← SUPERSEDED (disable or remove)
│           ├── bronze/ ← SUPERSEDED
│           ├── silver/ ← SUPERSEDED
│           └── gold/
│               └── dim_addresses.sql                          # GOLD.ADDRESS_LABELS
├── seeds/
│   └── discovery/
│       ├── factory_registry_seed.csv                          # RAW.DISCOVERY
│       └── bridge_event_signatures_seed.csv                   # RAW.DISCOVERY
```

### dbt_project.yml additions

```yaml
models:
  artemis_nextgen:
    # ... existing config ...
    discovery:
      +group: core
      +database: CORE
      +schema: DISCOVERY
      +materialized: incremental

seeds:
  artemis_nextgen:
    # ... existing config ...
    discovery:
      +database: RAW
      +schema: DISCOVERY
```

---

## Layer Summary

| Layer | System | Snowflake Location | What it does |
|-------|--------|--------------------|-------------|
| **1. Discovered Addresses** | Snowflake / dbt | `CORE.DISCOVERY` | Pure address registry: address universe + source provenance + timestamps. Built from GOLD.EVM facts. No classification booleans. |
| **2. Discovery Models** | dbt | `CORE.DISCOVERY` | On-chain logic (factory, token, bridge) + API-derived models. Produce domain-agnostic evidence rows. |
| **3. Data Providers** | dbt (RAW→GOLD) | Various | Flipside, Dune, Sigma, Quicknode labels normalized into evidence rows in CORE.DISCOVERY. |
| **4. Foxxed (Resolution Engine)** | FastAPI (Postgres for internal ops) | Reads/writes Snowflake | Reads evidence from `CORE.DISCOVERY.*` via Snowflake SQL. Resolves labels via human/AI/auto-approval. Writes resolved labels to `dim_addresses` via Snowflake SQL. |
| **5. dim_addresses** | Snowflake (Foxxed-managed) | `GOLD.ADDRESS_LABELS` | Published dimension. Foxxed writes resolved labels here directly. Labeled addresses only. |

---

## Layer 1: Discovered Addresses (Deep Dive)

**Model**: `fact_evm_discovered_addresses` (alias: `discovered_addresses`) | **FQN**: `CORE.DISCOVERY.DISCOVERED_ADDRESSES`

This is a **pure address registry** — it tracks which addresses exist on which chains and where they were seen. No classification booleans. Classification (contract/eoa, token, factory, proxy, etc.) is produced by evidence models in `discovery/evm/` and resolved by Foxxed onto `dim_addresses`.

### v1 scope: address universe + source provenance only

v1 is the minimal viable registry: address identity, source provenance (which data sources contributed each address), and timestamps. Classification booleans have been moved to evidence models (`fact_discovery_address_types`, `fact_discovery_deployment_info`). Heavy analytics (event_count, tx metrics, activity_tier) come later as a separate model.

### Why three source tables?

EVENTS + TRACES alone miss ~35% of addresses on chains without traces. FACT_TRANSACTIONS is required to close the gap.

| Source | Rows | Chains | What it captures |
|--------|------|--------|------------------|
| `GOLD.EVM.FACT_EVENTS` | 168.7B | 25 | Contracts that emit events, tx senders/receivers of event-producing txs |
| `GOLD.EVM.FACT_TRACES` | 16.6B | 2 (ETH + Linea, expanding) | Internal calls, contract creation, factory deployment, self-destruct, native transfers |
| `GOLD.EVM.FACT_TRANSACTIONS` | 54.2B | 26 | All tx senders + receivers — critical for native-only EOAs, failed-tx-only senders, silent contracts |

**Address gap analysis** (single day sample, % of addresses invisible from EVENTS+TRACES alone):

| Chain | % invisible | Cause |
|-------|-------------|-------|
| Tron | 69.5% | Native-only transfers dominate |
| BSC | 35.5% | Native transfers + failed txs (BSC events exclude failed txs) |
| Sei | 30.0% | Native-only EOAs |
| Base | 16.0% | Native transfers |
| Ethereum | **0%** | Full trace coverage fills all gaps |

> **Note**: Trace coverage is expanding to all chains. Once traces are available for all chains, the gap shrinks significantly — but FACT_TRANSACTIONS remains valuable for native-only EOAs that produce no events and no traces (pure value transfers between EOAs).

### Address extraction per source

| Source | Address columns extracted |
|--------|--------------------------|
| FACT_EVENTS | `CONTRACT_ADDRESS` (emitting contract), `TX_FROM_ADDRESS` (tx sender), `TX_TO_ADDRESS` (tx target) |
| FACT_TRACES | `FROM_ADDRESS` (caller/deployer), `TO_ADDRESS` (callee/deployed contract) |
| FACT_TRANSACTIONS | `FROM_ADDRESS` (tx sender), `TO_ADDRESS` (tx receiver) |

The address universe is the UNION DISTINCT of all address columns across all three sources.

### Classification → moved to evidence models

Classification booleans are NOT on the registry. They are produced as evidence rows by dedicated discovery models and resolved by Foxxed onto `dim_addresses`:

| Classification | Evidence model | Domain | Evidence label |
|---------------|---------------|--------|---------------|
| Contract detection | `fact_discovery_address_types` | `address_type` | `contract` |
| Token contract (ERC-20/721) | `fact_discovery_address_types` | `contract_type` | `token_contract` |
| Swap venue | `fact_discovery_address_types` | `contract_type` | `swap_venue` |
| Deployment metadata | `fact_discovery_deployment_info` | `deployment` | `deployed` |
| Factory (>=3 deploys) | `fact_discovery_deployment_info` | `contract_type` | `factory` |
| DELEGATECALL initiator | `fact_discovery_deployment_info` | `contract_type` | `delegatecall_initiator` |
| Self-destructed | `fact_discovery_deployment_info` | `contract_type` | `self_destructed` |

> **EOA** is not produced as explicit evidence. Foxxed derives it from the registry's `seen_in_txs = TRUE` + absence of `contract` evidence. This avoids the correctness hazard of premature EOA classification that regresses when contract evidence arrives later.

> **is_active**, **is_multi_chain**, **is_native_only** are derivable at query time from registry columns and are not materialized.

### Output schema (v1)

```sql
-- Identity
artemis_address_id              -- chain_id:address (surrogate PK)
address                         -- lowercased hex
artemis_chain_id
chain
vm_type

-- Source provenance
seen_in_events                  -- appeared in FACT_EVENTS
seen_in_txs                     -- appeared in FACT_TRANSACTIONS
seen_in_traces                  -- appeared in FACT_TRACES

-- Timestamps
first_seen_at                   -- earliest appearance across all sources
last_seen_at                    -- latest appearance across all sources

-- Audit
ingested_at
updated_at
```

**Deferred to v2** (separate analytics model): event_count, distinct_event_signatures, transfer_event_count, swap_event_count, active_days, unique_tx_senders, tx_sent_count, tx_received_count, unique_senders, total_native_value_received, total_gas_spent, failed_tx_count, contracts_deployed_count, activity_tier, labeling_priority.

### Materialization

| Property | Value |
|----------|-------|
| **Database** | `CORE` |
| **Schema** | `DISCOVERY` |
| **Alias** | `discovered_addresses` |
| **Materialization** | Incremental (merge on `artemis_address_id`) |
| **Grain** | One row per (address, chain) |
| **Unique key** | `artemis_address_id` = `artemis_chain_id:address` |
| **Cluster by** | `[artemis_chain_id, address]` |
| **Warehouse** | 2XL |
| **Incremental strategy** | 3-day lookback; merge on artemis_address_id |
| **Estimated scale** | Tens of millions of unique addresses per chain |
| **Group** | `core` |

### Data Model Audit (2026-03-25)

Audit of `fact_evm_discovered_addresses` identified 6 findings. 4 fixed, 1 partially fixed, 1 out of scope.

| # | Impact | Finding | Status | Notes |
|---|--------|---------|--------|-------|
| 1 | HIGH | **Monotonic booleans silently flip TRUE→FALSE** — merge strategy overwrites booleans when address is inactive in lookback window | **Fixed** | Added `LEFT JOIN {{ this }}` in incremental path; all booleans OR'd with existing values. Trace-dependent NULLs propagate via SQL's `NULL OR` semantics. `is_native_only` uses AND (monotonic FALSE-ward). `last_seen_at` protected with GREATEST. |
| 2 | HIGH | **Non-EVM chains not covered** — model only sources from GOLD.EVM tables; legacy Solana/Near/Ton/Sui/Ripple models still serve active consumers | **Out of scope** | v1 is EVM-only by design. Non-EVM discovery is a separate model/effort. Legacy consumers cannot migrate until non-EVM path exists. |
| 3 | MEDIUM | **Trace booleans COALESCE to FALSE instead of NULL** — impossible to distinguish "confirmed not a factory" from "unknown (no traces)" | **Fixed** | Removed 4 `COALESCE(..., FALSE)` calls. NULL propagates on traceless chains. |
| 4 | MEDIUM | **is_multi_chain half-broken in incremental** — new chain row gets TRUE but existing row on other chain stays FALSE | **Fixed** | Added post-hook `UPDATE` that sets `is_multi_chain = TRUE` for all addresses with >1 chain row after each merge. |
| 5 | MEDIUM | **No filter on event_removed or tx_succeeded** — reorged events and failed transactions included | **Partial** | Added `AND event_removed = false` to all 3 event CTEs. `tx_succeeded` filtering deliberately skipped — failed tx senders are still real EOAs. See TODO below. |
| 6 | LOW | **Only 29% of columns tested, 21% documented** | **Fixed** | All 22 columns documented. Added `not_null` tests on all non-nullable columns. Added model-level `dbt_utils.expression_is_true` tests for is_contract/is_eoa mutual exclusivity and address_type consistency. |

#### Scan Consolidation (2026-03-26)

Reduced source table scans from 11 → 4 using LATERAL FLATTEN + OBJECT_CONSTRUCT:

| Source | Before | After | Technique |
|--------|--------|-------|-----------|
| `fact_evm_events` (168B rows) | 3 scans | **1 scan** | LATERAL FLATTEN unpivots contract_address, tx_from, tx_to in a single pass |
| `fact_evm_traces` (16B rows) | 6 scans | **2 scans** | 1× LATERAL FLATTEN for address universe + 1× `trace_enrichment_base` for CREATE/DELEGATECALL/SELFDESTRUCT (type filter is <2% selective; derived CTEs reference the base) |
| `fact_evm_transactions` (54B rows) | 2 scans | **1 scan** | LATERAL FLATTEN unpivots from_address, to_address |

`OBJECT_CONSTRUCT` drops NULL keys, so only non-NULL addresses produce rows — no separate IS NOT NULL filters needed.

#### PR Review Feedback (2026-03-26)

**Chris's architectural feedback** — 4 inline comments + 2 review-level comments on PR #3430:

1. **Booleans should move off discovered_addresses** — Chris argues discovered_addresses should be a pure registry (address, chain, first_seen, last_seen). Classification booleans (is_contract, is_token, is_factory, etc.) are redundant with discovery models and fight the evidence-based architecture. They scan the same expensive tables twice — once for the registry, once for evidence. Booleans should become evidence from discovery models, resolved by Foxxed onto dim_addresses. **This is the key open design decision.**

2. **Confidence scoring doesn't belong on discovery models** — Discovery models produce evidence (found or didn't find). Confidence is a resolution-time concern assigned by Foxxed when weighing evidence across sources. Remove hardcoded confidence values from the evidence schema examples.

3. **Boolean priorities are discovery model priorities** — The priority ranking in the plan is really about which discovery models to build first, not a reason to bake booleans into the registry.

4. **Agree to defer heavy analytics** — Confirmed out of scope for v1.

**Claude bot reviews** — Multiple iterations flagged monotonic boolean corruption → **already fixed** by audit finding #1.

#### Remaining TODOs

- [x] **Design decision: booleans on/off discovered_addresses** — **RESOLVED (2026-03-26)**: Booleans moved to evidence models (`fact_discovery_address_types`, `fact_discovery_deployment_info`). Registry is now pure address universe + source provenance.
- [x] **Remove confidence from evidence schema examples** — **RESOLVED**: Removed from discovery model tables. Evidence models produce binary evidence, Foxxed assigns confidence at resolution time.
- [ ] **Decide on `tx_succeeded` filtering** (Finding #5) — Should addresses from failed transactions be excluded from the registry? Failed tx senders are real EOAs, but failed tx recipients may represent invalid/nonexistent contracts. Low practical impact but worth a design decision.
- [ ] **Non-EVM discovery model** (Finding #2) — Separate model needed for Solana, Near, Ton, Sui, Ripple, HyperEVM chains. Blocks migration of `dim_<chain>_eoa_addresses` and `dim_<chain>_contract_addresses` legacy models used by p2p macros and stablecoin metrics.
- [ ] **Enable model for production** — Model is currently `enabled=false`. Requires: clone prod table into dev, run incremental to validate, then enable + Dagster integration.
- [ ] **Post-hook performance** — The `is_multi_chain` post-hook UPDATE scans the full table. Monitor query cost once enabled; may need scoping to batch addresses only if expensive.

---

## Layer 2: Discovery Models

**Schema**: `CORE.DISCOVERY` | **Materialization**: Incremental (CORE-only, no RAW→SILVER medallion)

Discovery models produce **domain-agnostic evidence rows** about addresses. They materialize as incremental tables in `CORE.DISCOVERY`. Foxxed reads new rows via Snowflake SQL.

### Types of discovery

Discovery models read from **GOLD.EVM source tables** directly (events, traces, transactions) and/or use **configurable macros** that leverage the events dim to unpack decoded events.

| Type | Reads from | Example |
|------|-----------|---------|
| **Address type discovery** | `GOLD.EVM.FACT_EVENTS` + `FACT_TRACES` | "0xABC appears as contract_address → contract evidence" |
| **Deployment info discovery** | `GOLD.EVM.FACT_TRACES` | "0xABC deployed by 0xDEF via CREATE2, deploys 50+ contracts → factory evidence" |
| **Factory discovery** | Events dim (factory_deployment event_type) + macro-driven unpacking from `factory_registry_seed` | "Factory 0x1F98 emitted PoolCreated, decoded_log:pool = 0xABC → Uniswap V3 pool" |
| **Bridge discovery** | `GOLD.EVM.FACT_EVENTS` + `bridge_event_signatures_seed` | "0x123 emits TokensBridged → bridge contract" |
| **API-derived discovery** | Landing zone tables (JSON from external APIs) | "Meteora API says 0x456 is an LB pair pool" |
| **Custom one-off logic** | Various | "Maker vault join discovery (multi-hop trace + event parsing)" |

> **Note**: Confidence scoring is a resolution-time concern — Foxxed assigns confidence when weighing evidence across sources, not the discovery models themselves. Discovery models produce binary evidence (found or didn't find).

**Factory discovery uses the configurable macro pattern** (same as token_transfers): the events dim classifies factory deployment events with a distinct `event_type`, a macro drives the decoded_log unpacking keyed on `factory_registry_seed`, and the dedicated model materializes structured rows. No discovery model needs to touch raw DECODED_EVENTS or parse VARIANT JSON directly.

### Evidence schema: domain-agnostic

Evidence is not limited to application labeling. A single address can accumulate evidence across many **labeling domains**: application, contract_type, token_standard, geography, mev_type, entity, etc. Each domain maps to one (or a few) columns on `dim_addresses`. Foxxed resolves each domain independently.

All discovery models output the same flat schema:

```sql
address             -- lowercased hex
chain               -- e.g. 'ethereum'
domain              -- e.g. 'application', 'contract_type', 'deployment', 'geography', 'mev_type'
evidence_label      -- e.g. 'uniswap_v3', 'contract', 'token_contract', 'factory', 'sandwich'
source              -- e.g. 'factory_discovery', 'address_type_discovery', 'deployment_discovery'
discovered_at       -- block_timestamp or current_timestamp
metadata            -- JSON: deployer_address, factory_address, event details, etc. (optional)
```

> **Note**: No `confidence` column. Discovery models produce binary evidence (found or didn't find). Confidence is assigned by Foxxed at resolution time when weighing evidence across sources.

Example evidence rows for a single address:

| address | chain | domain | evidence_label | source |
|---------|-------|--------|----------------|--------|
| 0xABC | ethereum | address_type | contract | address_type_discovery |
| 0xABC | ethereum | contract_type | token_contract | address_type_discovery |
| 0xABC | ethereum | deployment | deployed | deployment_discovery |
| 0xABC | ethereum | application | uniswap_v3 | factory_discovery |
| 0xDEF | ethereum | contract_type | factory | deployment_discovery |

This means:
- **MEV classification isn't a separate table** — it's evidence in the `mev_type` domain
- **Token classification isn't special** — it's evidence in the `token_standard` domain
- **New labeling dimensions** (geography, entity, risk) are just new domains — no schema changes to the evidence pipeline, just new columns on `dim_addresses` and new resolution rules in Foxxed

### Generalized vs custom models

Most legacy protocol-specific models (Velodrome pools, Raydium pools, etc.) can be replaced by the **generalized factory discovery model** driven by `factory_registry_seed.csv`. A handful of models with non-standard logic remain as custom one-off discovery models.

| Legacy model category | v3 replacement |
|-----------------------|----------------|
| ~20 factory-derived models (Velodrome, Raydium, Sun V3, etc.) | One generalized `fact_discovery_factory_contracts` model + rows in `factory_registry_seed` |
| ~5 API-derived models (Meteora, Lista, etc.) | Individual `fact_discovery_*` models in `discovery/api/` |
| ~5 custom one-off models (Maker, PumpFun 2-hop, etc.) | Individual `fact_discovery_*` models in `discovery/custom/` |
| ~25 static address list models (treasuries, MasterChefs, etc.) | **Entered directly in Foxxed** — Foxxed is the primary interface, with periodic backup CSV exports for recoverability (not git-tracked seeds) |

### Directory structure

See [Schema & Database Architecture](#schema--database-architecture) for full directory layout. Discovery models live at `nextgen_dbt/models/discovery/{evm,api,custom}/` and seeds at `nextgen_dbt/seeds/discovery/`.

---

## Layer 3: Data Providers

Flipside, Dune, Sigma, Quicknode label data flows through the standard nextgendbt **RAW → BRONZE → SILVER → GOLD** pipeline — same as blocks, events, and transactions. At the GOLD layer, labels are normalized into the evidence schema (with `domain` column) and materialized in `CORE.DISCOVERY` for Foxxed to read.

| Provider | Source table | Domains produced | Strategy name |
|----------|-------------|-----------------|---------------|
| Flipside | `<CHAIN>_FLIPSIDE.CORE.dim_labels` | application, contract_type | `flipside_labels` |
| Dune | TBD | TBD | `dune_labels` |
| Sigma | `sigma_contracts_to_apps`, `sigma_tagged_scanner_contracts` | application, geography | `sigma_labels` |
| Quicknode | TBD | TBD | `quicknode_labels` |

---

## Layer 4: Foxxed (Resolution Engine)

Foxxed is a **CRUD application that operates directly on Snowflake**. It reads evidence, resolves labels, and writes results — all via Snowflake SQL. No S3 CSV, no cross-ETL, no Postgres label store.

### How Foxxed interacts with Snowflake

| Operation | What | How |
|-----------|------|-----|
| **Read evidence** | Query `CORE.DISCOVERY.*` tables | Snowflake SQL via existing connection |
| **Read address universe** | Query `CORE.DISCOVERY.DISCOVERED_ADDRESSES` | Snowflake SQL |
| **Write resolved labels** | Insert/update rows in `GOLD.ADDRESS_LABELS.DIM_ADDRESSES` | Snowflake SQL (SCD2 managed by Foxxed) |
| **Internal operations** | Review queue state, UI sessions, user management | Foxxed's own Postgres (Neon) |

### Existing Foxxed capabilities (already built)

| Capability | How it works |
|------------|-------------|
| **Evidence ingestion** | `label_evidence` table (append-only). Each row: strategy_name, raw_label, confidence, domain, metadata_json. Multiple rows per address from different strategies. |
| **Taxonomy matching** | `label_application_matches` table. Evidence labels matched against `applications` taxonomy (synced from `DIM_ALL_APPS_GOLD`). Confidence scoring. |
| **Proposal generation** | `label_proposals` table (SCD2). Best recommendation per address aggregated from all evidence + matches. |
| **Human review** | UI at `/review/proposals`. Approve, reject, override, request more info. Peer review workflow for edits. |
| **AI review** | Claude-powered recommendation engine. Auto-generates review suggestions. |
| **Upload API** | `POST /upload/submit` for non-dbt sources (manual uploads, external integrations). dbt-originated evidence is read from Snowflake directly. |
| **SCD2 audit trail** | All core entities versioned with `valid_from`/`valid_to`/`is_current`. Full history preserved. |

### Changes needed in Foxxed

| Area | Change | Priority |
|------|--------|----------|
| **Snowflake write access** | Add Snowflake write connection for `GOLD.ADDRESS_LABELS.DIM_ADDRESSES`. Currently Foxxed only reads from Snowflake. | High |
| **Read from CORE.DISCOVERY** | New evidence reader that queries `CORE.DISCOVERY.*` tables instead of relying on upload API for dbt-originated data. | High |
| **Domain-agnostic resolution** | Extend matching/proposal logic to resolve each evidence domain independently (application, contract_type, geography, mev_type, etc.) — not just application labels. | High |
| **Strategy registration** | Register dbt-originated strategies: `factory_discovery`, `token_discovery`, `bridge_discovery`, `flipside_labels`, `dune_labels`, etc. | High |
| **Auto-approval rules** | Add confidence-threshold-based auto-promotion that skips the proposal queue for high-confidence evidence. **[TODO: thresholds TBD]** | Medium |
| **Backup CSV export** | Periodic export of `dim_addresses` and static address entries for recoverability. Not the primary data path — just a safety net. | Low |

### Evidence schema mapping

| Discovery model output | Foxxed reads from Snowflake |
|-----------------------|----------------------------|
| `source` | `strategy_name` |
| `evidence_label` | `raw_label` |
| `domain` | `domain` (application, contract_type, geography, mev_type, etc.) |
| `confidence` | Used for matching + proposal ranking |
| `metadata` | `metadata_json` |
| `discovered_at` | `fetched_at` |

---

## Layer 5: dim_addresses (Foxxed-Managed)

**FQN**: `GOLD.ADDRESS_LABELS.DIM_ADDRESSES`

Foxxed writes resolved labels directly to this Snowflake table via SQL. It's not a dbt model that runs on a schedule — it's a table that Foxxed manages as a CRUD application. dbt creates the table structure; Foxxed populates and updates it.

**Labeled addresses only.** Downstream consumers (labeled transfers, stablecoin metrics) LEFT JOIN against dim_addresses — unlabeled addresses return NULL, whether or not they have a row.

**Full address universe lives in `CORE.DISCOVERY.DISCOVERED_ADDRESSES`** — Foxxed reads from there for triage. dim_addresses doesn't need analytics columns.

**SCD2 managed by Foxxed** — Foxxed tracks label changes with `valid_from`/`valid_to`/`is_current`. Full history preserved in the same table.

**Domain columns** — each evidence domain resolves to its own column(s):

```sql
-- Identity
address
chain
artemis_chain_id

-- Resolved labels (one column per domain, filled by Foxxed)
artemis_application_id          -- domain: application
name                            -- display name
contract_type                   -- domain: contract_type (pool, router, vault, etc.)
token_standard                  -- domain: token_standard (erc20, erc721, etc.)
is_token
is_fungible
mev_type                        -- domain: mev_type (sandwich, backrun, etc.)
geography                       -- domain: geography

-- SCD2 (managed by Foxxed)
valid_from
valid_to
is_current

-- Audit
source_strategy                 -- which strategy provided the winning label
evidence_count                  -- how many evidence rows contributed
resolved_at                     -- when Foxxed last resolved this address
```

**What moves OUT of dbt** (into Foxxed):
- Source priority resolution
- Evidence dedup and matching
- Override/suppress logic
- SCD2 on label changes
- Writing resolved labels

**What stays IN dbt**:
- Discovered Addresses (address universe + booleans) in CORE.DISCOVERY
- Discovery models (on-chain logic + evidence production) in CORE.DISCOVERY
- Data provider RAW→GOLD normalization
- Table DDL for dim_addresses (dbt creates the schema, Foxxed fills it)
- All downstream models (labeled transfers, stablecoin metrics, etc.)

---

## Key Design Decisions

### 1. Foxxed operates directly on Snowflake

Foxxed reads evidence from `CORE.DISCOVERY.*` and writes resolved labels to `GOLD.ADDRESS_LABELS.DIM_ADDRESSES` via Snowflake SQL. No S3 CSV, no external stages, no daily cron, no Postgres label store. Foxxed's Postgres is only for internal operations (review queues, UI state, user management). This eliminates an entire fragility layer.

### 2. Static address lists go through Foxxed, with backup exports

No more CSVs or hardcoded SQL VALUES lists in dbt. Static addresses (treasuries, MasterChefs, program addresses) are entered in Foxxed's UI or upload API. Foxxed periodically exports a backup CSV for recoverability — but the CSV is not the primary data path. Foxxed's SCD2 audit trail also serves as recovery mechanism.

### 3. Evidence is domain-agnostic

The evidence schema includes a `domain` column (application, contract_type, token_standard, geography, mev_type, entity, etc.). Foxxed resolves each domain independently. New labeling dimensions are just new domains — no schema changes to the evidence pipeline. This avoids separate tables per tag type (no `dim_mev_addresses`, `dim_address_geo_tags`, etc.).

### 4. Discovered Addresses is a pure registry

One concern: "this address exists on this chain." No classification booleans — those are evidence produced by discovery models and resolved by Foxxed. Source provenance (`seen_in_events`, `seen_in_txs`, `seen_in_traces`) tracks which data sources contributed each address. Named `discovered_addresses` (no `fact_` prefix, no `evm_` repetition in the alias).

### 5. v1 scope: registry + evidence models, no heavy analytics

The registry is the address universe + source provenance + timestamps. Classification is evidence from `fact_discovery_address_types` (contract/token_contract/swap_venue from events+traces) and `fact_discovery_deployment_info` (deployed/factory/delegatecall_initiator/self_destructed from traces). Heavy analytics (event_count, tx metrics, activity_tier) come later as a separate model.

### 6. Factory discovery uses the configurable macro pattern

Following the established token_transfers pattern: events dim classifies factory events → macro unpacks decoded_log → dedicated model materializes structured rows. Discovery models never touch raw DECODED_EVENTS or parse VARIANT JSON directly.

### 7. Three source tables for address universe

EVENTS + TRACES alone miss ~35% of addresses on chains without trace data. FACT_TRANSACTIONS closes this gap.

### 8. Trace-dependent columns are nullable by design

Booleans like `is_factory`, `is_proxy`, `deployer_address` require trace data. Today that's ETH + Linea only; as trace coverage expands, these fill in automatically with no schema changes needed.

### 9. Schema follows nextgendbt conventions

`CORE.DISCOVERY` for the address universe + evidence producers (new schema), `GOLD.ADDRESS_LABELS` for the published dimension (Foxxed-managed). Discovery models skip the RAW→SILVER medallion — they derive from CORE/GOLD inputs directly.

### 10. Auto-approval thresholds are TBD

For factory-discovered labels (confidence 1.0) and other high-confidence matches, Foxxed should be able to auto-approve without human review. The exact thresholds and rules are a future decision.

---

## Open Questions

1. ~~**Table names**~~ — **RESOLVED**: `discovered_addresses` in `CORE.DISCOVERY`, discovery models (`fact_discovery_*`) in `CORE.DISCOVERY`, `dim_addresses` in `GOLD.ADDRESS_LABELS`.
2. ~~**Evidence push mechanism**~~ — **RESOLVED**: Foxxed queries `CORE.DISCOVERY.*` via Snowflake SQL. No HTTP calls from dbt. Upload API remains for non-dbt sources (manual uploads, external integrations).
3. ~~**Foxxed scale strategy**~~ — **RESOLVED**: Evidence stays in Snowflake (CORE.DISCOVERY). Foxxed's Postgres is only for internal operations. No millions-of-rows scale concern for Postgres.
4. **Evidence domain values** — What are the exact `domain` values? Current candidates: application, contract_type, token_standard, geography, mev_type, entity, risk. How granular? Do we need a domain registry seed?
5. **Provider pipeline** — How do Flipside/Dune/Sigma/Quicknode RAW→GOLD models differ from blocks/events? Schema normalization strategy into the evidence format?
6. **Foxxed Snowflake write access** — What service account / role does Foxxed use to write to `GOLD.ADDRESS_LABELS.DIM_ADDRESSES`? Do we need a dedicated role with scoped write permissions?
7. **dim_addresses DDL ownership** — dbt creates the table schema, Foxxed fills it. How do schema migrations work? Does dbt `--full-refresh` clobber Foxxed's data?
8. **Legacy migration** — Sequencing for migrating the 57 legacy models. Which ones are critical path for stablecoin/transfer metrics? The existing `address_labels` RAW→SILVER pipeline should be disabled once v3 ships.
9. **Implementation plan** — PR sequence with scope per PR, which models ship `enabled: false` initially, migration/cutover plan, impact on existing `vw_evm_labeled_address_balances`.
