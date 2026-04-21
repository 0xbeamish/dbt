# EZ Metrics Nextgen — Catalog-Driven Design Spec

**Date:** 2026-04-20
**Author:** Akhil + Claude
**Status:** Draft
**Scope:** Replace hand-written `ez_*_metrics.sql` models and their twin API-side registrations (`MetricNames` enum, `catalog_metrics` list, `NEW_METRICS` dict) with a YAML catalog per entity that drives dbt model generation, API metric registration, and schema documentation from a single source of truth.

---

## 1. Goals & Constraints

### Primary Goals

1. **Single source of truth for metric semantics.** One YAML file per entity (chain, protocol, stablecoin, future: token, DAO, DEX pool) declares sources, measures, exposed metrics, dimensions, and provenance. Every downstream artifact — `ez_*_metrics.sql`, `schema.yml`, `MetricNames`, `catalog_metrics`, `NEW_METRICS`, API docs — is generated or validated against it.
2. **One-PR metric changes.** Adding a metric, a dimension, or a new chain to a protocol takes exactly one PR to the dbt repo. Downstream repos (gokustats-back-end, artemis-data-svc) pick up the change via automated dependency bumps.
3. **Drift impossible by construction.** CI enforces regenerate → `git diff --exit-code`. Hand-editing generated files fails the build.
4. **Preserve the legacy API contract during migration.** Generated `ez_*_metrics` models continue writing to `RESULTS.EZ_METRICS.*` with the same column shape that Django's `datahub.fetch_ez_metric` and FastAPI's `NEW_METRICS` dispatch expect. Cutover is gradual and reversible per entity.
5. **Document semantics that are currently tribal knowledge.** Every metric declares `unit`, `grain`, `category`, `aggregation`, and (for equivalents/aliases) `rationale`. PR 3810's `fees == revenue == chain_fees` alias collapse becomes an explicit `equivalent_to` + `rationale` pair, not a SQL comment.
6. **Compose across entities.** Shared bundles (`chain_fundamentals`, `market_data`, `lending_protocol`, `stablecoin_issuer`) are authored once and inherited. Fixing a turnover formula in one place propagates to every entity.

### Constraints

- **Legacy coexistence.** 520+ legacy `ez_*_metrics.sql` files in `dbt/models/projects/` continue to run during the multi-quarter migration. The catalog approach ships additively; no legacy model is deleted until its catalog replacement achieves ≥99.9% column-match parity over a 90-day historical window.
- **Nextgen GOLD is the data-sourcing floor.** Catalog-generated models read from `GOLD.EVM.*`, `GOLD.SVM.*`, and downstream unified fact tables — never from RAW or BRONZE directly. New chains not yet in nextgen GOLD cannot be catalogued until their unified fact tables land.
- **Existing compute classes stay hand-written Python.** FastAPI metric classes (`Fees`, `TVL`, `DAU`, `Price`, …) encapsulate real query logic, caching, and JSON shaping; the catalog declares *which* class + parameters, not *how* the class works.
- **Snowflake output schema is fixed.** Output continues to land in `RESULTS.EZ_METRICS.EZ_<ENTITY>_METRICS[_BY_<DIMENSION>]`. The internal TRANSFORM layer lands in nextgen schemas but does not replace the legacy contract.

### Non-Goals (This Spec)

- **dbt Semantic Layer / MetricFlow adoption.** The catalog schema is designed to map cleanly to `semantic_models:` + `metrics:` YAML, but migration to MetricFlow is deferred to a later phase. This spec does not commit to that path.
- **Replacing all 520 legacy models at once.** Migration is entity-by-entity, with stable as Phase 1. Legacy continues serving production during cutover.
- **Redesigning the API response shape.** Django's `datahub.fetch_ez_metric` and FastAPI's `/v2/asset/{id}/metric/{name}` endpoints keep their current shapes. This spec only changes how metrics get registered and how ez_metrics tables are assembled.
- **Migrating the `core_catalogcache` Postgres denormalization.** That denormalization layer remains; it reads from the same `RESULTS.EZ_METRICS` tables that catalog-generated dbt models write to.
- **PR 3810 as-shipped.** PR 3810 is blocked (see §9). Stable becomes the first catalog-native chain in Phase 1. Alex rewrites `ez_stable_metrics` against the catalog once Phase 0 scaffolding is ready.

---

## 2. Problem Statement

### What's broken today

**520+ hand-written wide SQL files.** Each `ez_<protocol>_metrics.sql` (plus up to seven `_by_<dimension>` variants) reimplements the same boilerplate: `LEFT JOIN dim_date_spine`, `COALESCE(..., 0)` per metric, incremental healing window, repeated CoinGecko macro invocation. A typical file has 20+ LEFT JOINs and 10-20 COALESCE expressions, most copy-pasted from sibling files.

**Three-step runbook for one metric.** Adding a single metric requires coordinated edits across:

| File | Repo | Edit type |
|---|---|---|
| `models/projects/<entity>/ez_<entity>_metrics.sql` | dbt | add column + CTE |
| `models/projects/<entity>/schema.yml` | dbt | column description |
| `artemis/core/models.py` `MetricNames` enum | gokustats-back-end | new enum value + Django migration |
| `artemis/catalog/metric.py` | gokustats-back-end | one `Metric(...)` entry per dimension (1-5 entries) |
| `artemis/catalog/adapters/<entity>.py` | gokustats-back-end | optional override |
| `src/app/constants/metric_constants.py` `NEW_METRICS` | artemis-data-svc | dict entry + class instance wiring |

3 repos, 5-6 files minimum, silent drift when any step is skipped (the API layer quietly stops surfacing the new column). Gokustats' own `CLAUDE.md` documents this as a "three-place runbook" requirement.

**Opaque semantics.** Metric meaning lives in a SQL comment, not in the registry. PR 3810's `ez_stable_metrics.sql` assigns `fees_native` to seven columns (`fees`, `revenue`, `chain_fees`, `burned_fee_allocation`, `passive_revenue`, `validator_fee_allocation`, `active_revenue`) with one SQL comment explaining the rationale. The registry doesn't capture this; a reader of `catalog/metric.py` sees seven independent `Metric()` objects with no hint they share provenance.

**Inheritance failures on shared formulas.** `token_turnover_fdv = 24h_volume / fdmc` appears in ~520 files. Fixing a division-by-zero edge case means editing all of them.

**The PR 3810 critique specifically.** PR 3810 establishes the nextgen `ez_metrics` pattern and it is a faithful copy of the legacy pattern into the `nextgen_dbt/` folder. It:
- Writes to `RESULTS.EZ_METRICS` (legacy schema) with wide columns
- Copies `ez_metrics_incremental` macro from legacy verbatim
- Hand-writes the `LEFT JOIN date_spine + COALESCE` plumbing
- Bakes in API-compat column aliases (`chain_txns` alongside `txns`) without documenting them
- Preserves the "column name is the metric name" contract that couples the wide schema to every API caller

If merged, it teaches future nextgen migrations to clone this template. That is the debt this spec eliminates before it accumulates.

---

## 3. Approach Overview

### The pivot

Replace hand-maintained declarations with a YAML catalog per entity. Two dbt macros (`generate_fact`, `generate_ez_metrics`) read the catalog at compile-time to emit narrow TRANSFORM fact tables and wide EZ-METRICS views. A Python package, `artemis-metric-catalog`, is published from the dbt repo on every catalog change and consumed by both backends, collapsing their hand-maintained registries to ~30 lines of glue each.

### High-level architecture

```
     HUMAN
       │ edit catalog/<kind>/<entity>.yml
       ▼
  ┌─────────────────────────────────────┐
  │  catalog/ (YAML source of truth)    │
  └─────────────────────────────────────┘
       │                          │
       │ compile-time read        │ package publish
       ▼                          ▼
  ┌─────────────────┐    ┌────────────────────────┐
  │ dbt macros      │    │ artemis-metric-catalog │
  │ generate_fact() │    │   pip package          │
  │ generate_ez_... │    │                        │
  └────────┬────────┘    └─────────┬──────────────┘
           │                       │
           │                       │ uv/pip install
           ▼                       ▼
  ┌─────────────────┐    ┌────────────────────────┐
  │ TRANSFORM +     │    │ gokustats-back-end     │
  │ EZ_METRICS      │    │ artemis-data-svc       │
  │ Snowflake       │    │ (generated registries) │
  │ models          │    └────────────────────────┘
  └─────────────────┘
```

### Why now

1. Legacy per-model copy-paste compounds with every new chain (Aave on Linea is 15 file edits today).
2. Nextgen's unified GOLD layer (`fact_evm_transactions`, `fact_evm_decoded_events`, `fact_evm_token_transfers`, SVM equivalents) already provides the cross-chain facts that make catalog-driven generation feasible.
3. PR 3810 is about to establish a legacy-rooted template for all future nextgen `ez_*_metrics`. Blocking now avoids a compounding migration.
4. The compute-kinds audit (§App A) shows ~13 closed discriminators cover ~95% of today's 200+ metrics. The catalog schema is tractable, not open-ended.

---

## 4. The Catalog

### 4.1 File layout

```
dbt/nextgen_dbt/metrics/catalog/
├── _shared/                              # reusable metric bundles
│   ├── chain_fundamentals.yml            # txns, dau, fees_native, base_fees_native, priority_fees_native
│   ├── market_data.yml                   # price, market_cap, fdmc, token_volume, turnover_*
│   ├── lending_protocol.yml              # deposits, loans, interest_revenue, flashloan_fees, liquidations
│   └── stablecoin_issuer.yml             # circulating_supply, transfer_volume, mint_burn, holders
│
├── _dimensions/                          # contract / mint / label registries
│   ├── dim_aave_contracts.yml            # SCD2 pool registry per chain + version
│   ├── dim_usdc_contracts.yml            # SCD2 USDC contracts + Solana mint
│   ├── dim_addresses.yml                 # ref to CORE.DOMAIN.dim_addresses (Foxxed output)
│   └── …
│
├── chains/
│   ├── ethereum.yml                      # inherits [chain_fundamentals, market_data] + beacon + mev
│   ├── solana.yml                        # inherits [chain_fundamentals, market_data] (SVM sources)
│   ├── arbitrum.yml                      # inherits [chain_fundamentals, market_data] + l1_data_cost
│   └── stable.yml                        # inherits [chain_fundamentals, market_data]
│
├── protocols/
│   └── aave.yml
│
└── stablecoins/
    └── usdc.yml
```

### 4.2 Catalog file schema

Every catalog file is a YAML document validated against `metrics/catalog/_schema/catalog.schema.json`. Top-level structure:

```yaml
kind: chain | protocol | stablecoin | token | bundle
id: <string>                              # stable key, e.g. "aave"
artemis_id: <string>                      # matches Django's asset_id

# For chains
vm: evm | svm | …
launch_date: <YYYY-MM-DD>
coingecko_id: <string>                    # optional, drives market_data bundle

# For protocols
deployed_on: [<chain_id>, …]              # which chains this entity spans
contracts_dim: <dim_name>                 # points at _dimensions/ registry
default_dimensions: [total, by_chain, by_token, by_label, by_address_with_labels, …]
label_dim: dim_addresses                  # optional; required if any dimension references labels

# For stablecoins
issued_on:
  evm: [<chain_id>, …]
  svm: [<chain_id>, …]

inherits: [<bundle_name>, …]              # pulls in shared metric sets

sources:                                  # declares TRANSFORM fact-table inputs
  <source_name>:
    ref: <dbt_model_name>                 # or macro: <macro_name> for non-dbt sources
    filter: "<sql_where_clause>"
    group_by: "<sql_group_by>"
    label_join:                           # optional; enables by_label/by_address_with_labels
      dim: <dim_name>                     #   usually dim_addresses
      on: <column>                        #   e.g. from_address | contract_address
    measures:
      - { name: <name>, sql: "<agg_expr>" }
      - …

metrics:                                  # declares EZ-METRICS wide columns
  - name: <string>                        # becomes MetricNames.<NAME_UPPER>
    compute:
      kind: <discriminator>
      <kind-specific fields>
      where: "<sql_filter>"               # optional; inline filter at compute time
                                          #   (e.g., "label_category = 'mev_searcher'")
    unit: usd | token | count | ratio | percentage | ...
    grain: day | week | month
    category: usage | fees | revenue | market | staking | lending | …
    aggregation: sum | average | first | last | count_distinct
    tags: [<tag>, …]
    methodology: <string, optional>
    rationale: <string, required for equivalent_to / alias_of>
    dimensions: [total, by_chain, by_label, by_address_with_labels, …]
                                          # subset of default_dimensions; defaults to [total]

compute_class_overrides:                  # optional; maps metric name to FastAPI class
  <metric_name>: <class_name>
```

### 4.3 Compute kinds — the tagged union

The `metrics[].compute.kind` field is a closed discriminator. Every metric must declare exactly one kind.

| Kind | Purpose | Required fields |
|---|---|---|
| `dbt_sql` | Value comes from a source measure aggregated in dbt | `source: <source_name>.<measure_name>` (or inline `source` + `sql`), optional `where: <sql_filter>` (e.g. `label_category = 'mev_searcher'`) |
| `expression` | Value is an arithmetic expression over other catalog metrics | `expression: "<sql_fragment>"` |
| `equivalent_to` | Metric is an alias of another catalog metric with explicit rationale | `equivalent_to: <metric_name>`, `rationale: <string>` |
| `alias_of` | Pure renaming (e.g., `chain_txns` = `txns`) during legacy cutover | `alias_of: <metric_name>` |
| `defillama` | DeFiLlama API | `slug: <string>`, `field: tvl \| fees \| revenue \| volume` |
| `coingecko` | CoinGecko (live or cached is a runtime choice of the compute class, not catalog-visible) | `coingecko_id: <string>`, `field: price \| market_cap \| fdmc \| volume \| turnover_c \| turnover_fdv` |
| `bam` | BAM DataHub | `entity_id: <string>`, `metric: <string>` |
| `intrinio` | Equities fundamentals | `ticker: <string>`, `field: <string>` |
| `postgres_direct` | Raw SQL against Postgres replica (NFT floor prices, chain-level retention) | `table: <string>`, `value_column: <string>`, optional `where: <string>` |
| `duckdb_federated` | DuckDB federation against Snowflake (app-level retention) | `query_template: <name>` |
| `ratio` | Derived as numerator / denominator over other catalog metrics | `numerator: <metric_name>`, `denominator: <metric_name>` |
| `aggregation` | Time-window aggregation (L7_FEES, L30_DAU) | `source: <metric_name>`, `window: 7d \| 30d \| 90d`, `fn: sum \| avg \| max \| min` |
| `moving_average` | Rolling average | `source: <metric_name>`, `window: 7d \| 30d \| 90d` |
| `volatility` | Annualized volatility | `source: <metric_name>` (usually `price`), `window: 30d \| 90d \| 180d \| 360d` |
| `pct_change` | Percent change over window | `source: <metric_name>`, `window: 24h \| 7d \| 30d` |
| `custom_python` | Escape hatch for genuinely one-off compute | `class: "<import.path.ClassName>"`, `params: { … }` |

**`custom_python` governance.** The catalog schema allows it but CI counts usage per chain. A chain/protocol with >10% of its metrics in `custom_python` triggers a review flag — signal that the taxonomy isn't capturing the domain. Expected use: the ~8-10 audited one-offs today (DeFi web scraper, Total greed/fear HTTP, Altcoin/Outerlands custom Snowflake, app-level retention).

### 4.4 Shared bundles (inheritance)

Bundles are catalog files with `kind: bundle`. They declare partial metric sets and required source names. An entity catalog `inherits: [bundle_name, …]` to pull the bundle's metrics in.

Example bundle:

```yaml
# catalog/_shared/chain_fundamentals.yml
kind: bundle
id: chain_fundamentals
requires_sources: [transactions, blocks]

metrics:
  - name: txns
    compute: { kind: dbt_sql, source: transactions.txns }
    unit: count
    grain: day
    category: usage
    aggregation: sum
  - name: dau
    compute: { kind: dbt_sql, source: transactions.dau }
    unit: count
    grain: day
    category: usage
    aggregation: average        # unique counts must be averaged, not summed
  - name: fees_native
    compute: { kind: dbt_sql, source: transactions.fees_native }
    unit: token
    grain: day
    category: fees
    aggregation: sum
  - name: base_fees_native
    compute: { kind: dbt_sql, source: blocks.base_fees_native }
    unit: token
    grain: day
    category: fees
    aggregation: sum
  - name: priority_fees_native
    compute:
      kind: expression
      expression: "fees_native - coalesce(base_fees_native, 0)"
    unit: token
    grain: day
    category: fees
    aggregation: sum
```

**Inheritance semantics:**

- **Shallow.** A chain catalog inherits from zero or more bundles. Bundles do not inherit from other bundles. (Explicit rejection of deep inheritance to avoid diamond-shaped merges.)
- **Entity-to-entity inheritance is not allowed.** Arbitrum does not inherit from Ethereum; both inherit from `chain_fundamentals`.
- **Required sources must be declared.** If a bundle declares `requires_sources: [transactions, blocks]`, the inheriting catalog must define those source names in its `sources:` section. CI rejects missing sources.
- **Override.** An entity catalog's `metrics:` section may redefine a metric declared in an inherited bundle (e.g., Solana's `dau` may use a different source than the EVM default). The entity definition wins; CI logs overrides for visibility.

### 4.5 Worked examples

#### 4.5.1 Chain: `stable`

```yaml
# catalog/chains/stable.yml
kind: chain
id: stable
artemis_id: stable
vm: evm
launch_date: 2025-11-21
coingecko_id: stable-2

inherits: [chain_fundamentals, market_data]

sources:
  transactions:
    ref: fact_evm_transactions
    filter: "chain = 'stable'"
    group_by: "block_timestamp::date"
    measures:
      - { name: txns,        sql: "count(*)" }
      - { name: dau,         sql: "count(distinct from_address)" }
      - { name: fees_native, sql: "sum(tx_fee)" }
  blocks:
    ref: fact_evm_blocks
    filter: "chain = 'stable'"
    group_by: "block_timestamp::date"
    measures:
      - { name: base_fees_native, sql: "sum((base_fee_per_gas * gas_used) / 1e18)" }
  market:
    macro: get_coingecko_metrics
    args: { coingecko_id: "stable-2" }

metrics:
  # inherited from chain_fundamentals + market_data: txns, dau, fees_native, base_fees_native,
  #   priority_fees_native, price, market_cap, fdmc, token_volume, token_turnover_circulating,
  #   token_turnover_fdv

  # stable-specific equivalents with explicit rationale
  - name: fees
    compute: { kind: equivalent_to, equivalent_to: fees_native }
    unit: usd
    grain: day
    category: fees
    rationale: "Stable's gas is paid in USDT0 pegged ≈ $1; native fees ≈ USD fees."
  - name: revenue
    compute: { kind: equivalent_to, equivalent_to: fees }
    unit: usd
    grain: day
    category: revenue
    rationale: "Single-validator chain; 100% of fees accrue to operator."
  - name: burned_fee_allocation
    compute: { kind: equivalent_to, equivalent_to: base_fees_native }
    unit: token
    rationale: "EIP-1559 base fees are burned."
  - name: passive_revenue
    compute: { kind: equivalent_to, equivalent_to: base_fees_native }
    unit: usd
    rationale: "Base fees in USDT0 ≈ USD."
  - name: validator_fee_allocation
    compute: { kind: equivalent_to, equivalent_to: priority_fees_native }
    unit: token
  - name: active_revenue
    compute: { kind: equivalent_to, equivalent_to: priority_fees_native }
    unit: usd

  # API-compat aliases (explicit during cutover)
  - { name: chain_txns, compute: { kind: alias_of, alias_of: txns } }
  - { name: chain_dau,  compute: { kind: alias_of, alias_of: dau  } }
  - { name: chain_fees, compute: { kind: alias_of, alias_of: fees } }
```

Generated from this file: `fact_stable_fundamental_metrics.sql` (TRANSFORM layer), `ez_stable_metrics.sql` (EZ layer, wide, writes to `RESULTS.EZ_METRICS.EZ_STABLE_METRICS`), `_schema.yml` with per-column descriptions, plus `artemis-metric-catalog` package entries for Django + FastAPI.

#### 4.5.2 Protocol: `aave` (multi-chain)

```yaml
# catalog/protocols/aave.yml
kind: protocol
id: aave
artemis_id: aave
coingecko_id: aave

inherits: [lending_protocol, market_data]

deployed_on: [ethereum, arbitrum, optimism, polygon, base, avalanche]
contracts_dim: dim_aave_contracts              # SCD2 registry of pool addresses per chain + version
default_dimensions: [total, by_chain, by_token, by_version]

sources:
  positions:
    ref: fact_aave_positions
    filter: "chain in {{ deployed_on }}"
    group_by: "date"                           # plus dimension columns when rolling by_X
    measures:
      - { name: deposits_native,      sql: "sum(deposits_native)" }
      - { name: borrows_native,       sql: "sum(borrows_native)" }
      - { name: interest_revenue_usd, sql: "sum(interest_revenue_usd)" }
  flashloans:
    ref: fact_aave_flashloans
    filter: "chain in {{ deployed_on }}"
    group_by: "date"
    measures:
      - { name: flashloan_fees_usd, sql: "sum(fee_usd)" }
  market:
    macro: get_coingecko_metrics
    args: { coingecko_id: "aave" }

metrics:
  # inherited: deposits, loans, interest_revenue, flashloan_fees, liquidations, tvl (partial),
  #   plus market_data bundle

  - name: tvl
    compute:
      kind: expression
      expression: "deposits_native - borrows_native"
    unit: usd
    category: lending
    dimensions: [total, by_chain, by_token]

  - name: fees
    compute:
      kind: expression
      expression: "interest_revenue + flashloan_fees"
    unit: usd
    category: fees
    dimensions: [total, by_chain]

  - name: revenue
    compute: { kind: equivalent_to, equivalent_to: fees }
    rationale: "Protocol revenue == protocol fees for Aave; no reserve-factor split at the core level."
    unit: usd
    dimensions: [total, by_chain]
```

One catalog file generates: `fact_aave_positions`, `fact_aave_flashloans`, `fact_aave_positions_by_chain`, `fact_aave_positions_by_token`, `fact_aave_positions_by_version`, plus `ez_aave_metrics`, `ez_aave_metrics_by_chain`, `ez_aave_metrics_by_token`, `ez_aave_metrics_by_version` — each with incremental merge into `RESULTS.EZ_METRICS.*`. Adding Aave on Linea = add `linea` to `deployed_on` plus one row in `dim_aave_contracts.yml`.

#### 4.5.3 Stablecoin: `usdc` (cross-VM)

```yaml
# catalog/stablecoins/usdc.yml
kind: stablecoin
id: usdc
artemis_id: usdc
coingecko_id: usd-coin

inherits: [stablecoin_issuer, market_data]

issued_on:
  evm: [ethereum, arbitrum, base, polygon, optimism]
  svm: [solana]
contracts_dim: dim_usdc_contracts
default_dimensions: [total, by_chain]

sources:
  transfers_evm:
    ref: fact_evm_token_transfers
    filter: |
      chain in {{ issued_on.evm }}
      and contract in (select address from {{ ref('dim_usdc_contracts') }}
                        where chain in {{ issued_on.evm }})
    group_by: "date, chain"
    measures:
      - { name: transfer_volume_usd, sql: "sum(amount_usd)" }
      - { name: transfer_count,      sql: "count(*)" }
  transfers_svm:
    ref: fact_svm_token_transfers
    filter: |
      mint in (select mint from {{ ref('dim_usdc_contracts') }} where chain = 'solana')
    group_by: "date"                           # chain=solana is a constant
    measures:
      - { name: transfer_volume_usd, sql: "sum(amount_usd)" }
      - { name: transfer_count,      sql: "count(*)" }

metrics:
  # inherited: circulating_supply, transfer_volume, transfer_count, mint_burn, holders, + market_data
```

The generator unions `transfers_evm` and `transfers_svm` into `fact_usdc_transfers` with a `chain` column (constant `'solana'` for the SVM rows). Adding USDC on a new EVM chain = one line in `issued_on.evm` and one row in `dim_usdc_contracts.yml`.

### 4.6 Address labels and CORE.DISCOVERY integration

Address labels are a first-class concept in the catalog, consumed from the nextgen labeling pipeline shipped in [Artemis-xyz/dbt#3430](https://github.com/Artemis-xyz/dbt/pull/3430).

#### 4.6.1 Upstream architecture (out of scope for this spec, summarized for context)

```
GOLD.EVM.{FACT_EVENTS, FACT_TRACES, FACT_TRANSACTIONS}
    │
    ▼
CORE.DISCOVERY
    ├─ discovered_addresses              (pure address registry + provenance)
    ├─ fact_discovery_address_types      (evidence: contract, erc20, swap_venue)
    ├─ fact_discovery_deployment_info    (evidence: deployed, factory, self_destructed)
    └─ fact_discovery_factory_contracts  (evidence: factory children)
    │
    ▼
Foxxed (external application)            (resolves evidence → labels with confidence)
    │
    ▼
CORE.DOMAIN.dim_addresses                (resolved: address, chain, label_category, confidence, …)
```

The catalog consumes `CORE.DOMAIN.dim_addresses` as a dimension registry. It does not model discovery evidence, Foxxed resolution logic, or factory expansion — those are owned by the discovery pipeline.

#### 4.6.2 `_dimensions/dim_addresses.yml`

```yaml
kind: dimension_registry
id: dim_addresses
ref: dim_addresses                        # CORE.DOMAIN.dim_addresses
description: "Resolved address labels produced by Foxxed from CORE.DISCOVERY evidence."

# Columns the catalog generator can reference
label_column: label_category              # e.g. exchange, mev_searcher, dao, dex_venue, bot, sybil, eoa
confidence_column: confidence
address_column: address
chain_column: chain

# Acceptable label categories (for validation of where: and filter: clauses)
accepted_labels:
  - exchange
  - mev_searcher
  - dao
  - defi_protocol
  - dex_venue
  - bot
  - sybil
  - eoa
  - contract_other
```

#### 4.6.3 Two ways the catalog uses labels

**As a filter** (per-metric): a metric is defined as the aggregation restricted to an address class. Lives as a normal column in the wide `ez_*_metrics` view.

```yaml
# catalog/chains/ethereum.yml   (excerpt)
sources:
  transactions:
    ref: fact_evm_transactions
    filter: "chain = 'ethereum'"
    group_by: "block_timestamp::date"
    label_join:
      dim: dim_addresses
      on: from_address
    measures:
      - { name: txns,        sql: "count(*)" }
      - { name: dau,         sql: "count(distinct from_address)" }
      - { name: fees_native, sql: "sum(tx_fee)" }

metrics:
  # label-filtered variants (appear as columns alongside dau, fees_native)
  - name: human_dau
    compute:
      kind: dbt_sql
      source: transactions
      sql: "count(distinct from_address)"
      where: "label_category not in ('bot', 'sybil')"
    unit: count
    category: usage
    methodology: "DAU excluding addresses labeled bot or sybil by Foxxed."

  - name: mev_fees_native
    compute:
      kind: dbt_sql
      source: transactions
      sql: "sum(tx_fee)"
      where: "label_category = 'mev_searcher'"
    unit: token
    category: fees

  - name: dex_volume_native
    compute:
      kind: dbt_sql
      source: transactions
      sql: "sum(value)"
      where: "label_category = 'dex_venue'"
    unit: token
    category: usage
```

The `where:` clause references columns produced by the `label_join` in the source. CI validates that label category strings appear in `dim_addresses.yml`'s `accepted_labels`.

**As a dimension** (catalog-level): every metric can be rolled up by `label_category` or joined per-address with its label attached. Replaces legacy `ez_*_metrics_by_address_with_labels.sql` (26+ files today).

```yaml
# catalog/chains/ethereum.yml   (excerpt continued)
default_dimensions: [total, by_chain, by_label, by_address_with_labels]
label_dim: dim_addresses

metrics:
  - name: dau
    compute: { kind: dbt_sql, source: transactions.dau }
    dimensions: [total, by_label, by_address_with_labels]
    # by_label generates: ez_ethereum_metrics_by_label (grain: date × label_category)
    # by_address_with_labels generates: ez_ethereum_metrics_by_address_with_labels
    #   (grain: date × address, with label_category attached as a non-grouping column)
```

From this one catalog file, the generator emits:
- `ez_ethereum_metrics.sql` — TOTAL, one row per date, includes all label-filter columns (`human_dau`, `mev_fees_native`, `dex_volume_native`) alongside unfiltered `dau`, `fees_native`.
- `ez_ethereum_metrics_by_label.sql` — one row per (date, label_category), with unfiltered metrics broken down by label.
- `ez_ethereum_metrics_by_address_with_labels.sql` — one row per (date, address), with `label_category` attached.

#### 4.6.4 Confidence and SCD2 handling

`dim_addresses` is an SCD2 table with a `confidence` column. The catalog's default is:
- For filter/dimension use, take the current (`is_current = true`) resolved label.
- For confidence, use `>= 0.8` as the inclusion threshold unless the dimension registry overrides it.
- Override per catalog file via `label_confidence_threshold: 0.7` on the entity.

Time-travelling labels (point-in-time resolution: "what label did this address have on 2025-06-01?") is out of scope for Phase 1; catalog uses current labels. Note as a future extension in §13.

#### 4.6.5 Phasing note

The address-labels integration lands in **Phase 2 (ethereum migration)**, which is the first entity where labels carry real information. Phase 1 (stable) does not use labels. Dimension registry (`dim_addresses.yml`) and `label_join`/`where:` support in the generator are scaffolded during Phase 0 but only activated when ethereum catalogs them.

---

## 5. Generation

### 5.1 dbt macros

**`generate_fact(entity_id)`** — reads `catalog/<kind>/<entity_id>.yml` at compile time, walks the `sources:` block, and emits a `WITH … SELECT` that computes all measures per source and stitches them via `FULL OUTER JOIN` on `date` (and dimension columns when applicable). Output is the TRANSFORM fact table.

For stable, `generate_fact('stable')` emits:

```sql
-- compiled output of fact_stable_fundamental_metrics.sql
with transactions as (
    select
        block_timestamp::date as date
        , count(*)                    as txns
        , count(distinct from_address) as dau
        , sum(tx_fee)                  as fees_native
    from {{ ref('fact_evm_transactions') }}
    where chain = 'stable'
    group by 1
),
blocks as (
    select
        block_timestamp::date as date
        , sum((base_fee_per_gas * gas_used) / 1e18) as base_fees_native
    from {{ ref('fact_evm_blocks') }}
    where chain = 'stable'
    group by 1
)
select
    coalesce(t.date, b.date) as date
    , t.txns, t.dau, t.fees_native
    , b.base_fees_native
from transactions t
full outer join blocks b using (date)
where date < current_date
```

**`generate_ez_metrics(entity_id)`** — reads the same catalog, walks the `metrics:` block, topologically orders expressions and equivalents (so `priority_fees_native` computes before `validator_fee_allocation` aliases it), and emits a wide `SELECT` from the TRANSFORM fact + market source + date_spine. Output is the EZ_METRICS wide view.

Both macros support a `{dimension_suffix}` parameter to generate `_by_<dim>` variants. The catalog's `dimensions:` declaration drives which variants get generated.

**`ez_metrics_incremental(date_column)`** — incremental healing window macro. Shared by all generated ez_metrics models. Unchanged from legacy.

### 5.2 `artemis-metric-catalog` Python package

Published from the dbt repo's CI on every catalog merge. Versioned semver. Contents:

```
artemis_metric_catalog/
├── __init__.py
├── enums.py                      # MetricNames TextChoices-compatible Enum
├── registry.py                   # ALL_METRICS: list[MetricDefinition] dataclasses
├── bundles.py                    # resolved inheritance
├── compute_hints.py              # (entity, metric) -> FastAPI class name
├── catalog/                      # raw YAML files (for runtime introspection)
│   ├── chains/*.yml
│   ├── protocols/*.yml
│   └── …
└── py.typed
```

Package build step is a Python script in the dbt repo (`scripts/build_metric_catalog.py`) that:

1. Validates every YAML against JSON schema.
2. Resolves inheritance (expands bundles into each inheriting entity's metric list).
3. Generates `MetricNames` Enum with all catalog metric names, uppercase.
4. Generates `ALL_METRICS` with one `MetricDefinition` per (entity, metric, dimension) tuple.
5. Generates `COMPUTE_CLASS_HINTS` from `compute_class_overrides` + defaults per `compute.kind`.
6. Copies raw YAML into the package for runtime introspection.

Published to internal PyPI. Gokustats + artemis-data-svc depend on it via `uv`.

### 5.3 What gets generated per catalog merge

For a catalog change touching `catalog/chains/stable.yml`, CI produces:

**In the dbt repo (committed as generated files):**

```sql
-- nextgen_dbt/models/transform/stable/fact_stable_fundamental_metrics.sql
-- GENERATED FROM catalog/chains/stable.yml — DO NOT EDIT
{{ config(materialized='incremental', group='stable',
          snowflake_warehouse='NEXTGEN_STABLE_SMALL',
          unique_key=['date']) }}
{{ generate_fact('stable') }}
```

```sql
-- nextgen_dbt/models/metrics/stable/ez_stable_metrics.sql
-- GENERATED FROM catalog/chains/stable.yml — DO NOT EDIT
{{ config(materialized='incremental', incremental_strategy='merge',
          database='RESULTS', schema='EZ_METRICS',
          unique_key=['date'], on_schema_change='append_new_columns',
          group='stable') }}
{{ generate_ez_metrics('stable') }}
```

```yaml
# nextgen_dbt/models/metrics/stable/_schema.yml (GENERATED)
version: 2
models:
  - name: ez_stable_metrics
    description: "EZ metrics for stable chain — generated from catalog/chains/stable.yml"
    columns:
      - name: date
        tests: [not_null, unique]
      - name: txns
        description: "Daily transaction count (count(*) from fact_evm_transactions)"
        tests: [not_null, dbt_utils.expression_is_true: "txns >= 0"]
      # …one column block per catalog metric
```

**As the `artemis-metric-catalog` package:**

```python
# artemis_metric_catalog/enums.py  (GENERATED)
from enum import Enum
class MetricNames(str, Enum):
    TXNS = "TXNS"
    DAU = "DAU"
    FEES = "FEES"
    CHAIN_TXNS = "CHAIN_TXNS"
    # …

# artemis_metric_catalog/registry.py  (GENERATED)
from dataclasses import dataclass
from .enums import MetricNames

@dataclass(frozen=True)
class MetricDefinition:
    name: MetricNames
    entity_id: str
    dimension: str           # "total" | "chain" | "token" | ...
    unit: str
    grain: str
    category: str
    aggregation: str
    compute_kind: str        # "dbt_sql" | "defillama" | ...
    compute_params: dict
    rationale: str | None
    methodology: str | None
    tags: tuple[str, ...]

ALL_METRICS: list[MetricDefinition] = [
    MetricDefinition(
        name=MetricNames.TXNS, entity_id="stable", dimension="total",
        unit="count", grain="day", category="usage", aggregation="sum",
        compute_kind="dbt_sql",
        compute_params={"source": "transactions.txns"},
        rationale=None, methodology=None, tags=(),
    ),
    # …
]
```

---

## 6. Cross-repo distribution

### 6.1 Package publish pipeline

On merge to `main` in the dbt repo that touches `catalog/**`:

1. `scripts/build_metric_catalog.py` runs → produces the `artemis_metric_catalog/` directory.
2. Version bumped (semver) — patch for metric additions, minor for schema extensions, major for breaking changes.
3. Package published to internal PyPI (Artemis workspace).
4. Automation opens two dep-bump PRs: one in `gokustats-back-end`, one in `artemis-data-svc`.

### 6.2 Consumer integration

**gokustats-back-end.** After dep bump:

```python
# gokustats/artemis/core/models.py
from artemis_metric_catalog import MetricNames     # replaces hand-maintained TextChoices

# Django ORM sees an enum change → `makemigrations` auto-generates a migration
```

```python
# gokustats/artemis/catalog/registry.py  (hand-written glue, ~30 lines)
from artemis_metric_catalog import ALL_METRICS
from artemis.catalog.metric import Metric
from artemis.core.models import Granularity, DimensionTypes, MetricType, MetricAggregationTypes, UnitTypes

def _to_internal(m):
    return Metric(
        name=m.name,
        description=m.rationale or m.name.value.replace("_", " ").title(),
        metric_type=MetricType.POINT_IN_TIME if m.category == "market" else MetricType.PERIOD_OF_TIME,
        granularity=Granularity[m.grain.upper()],
        dimension_type=DimensionTypes[m.dimension.upper()],
        aggregation_type=MetricAggregationTypes[m.aggregation.upper()],
        unit=UnitTypes[m.unit.upper()],
        methodology=m.methodology,
        tags=list(m.tags),
    )

catalog_metrics = [_to_internal(m) for m in ALL_METRICS]
```

The existing 10,740-line `catalog/metric.py` shrinks to this adapter. Legacy adapters (Flipside custom fetchers, web scraper, etc.) remain untouched — the catalog describes their existence via `compute_kind: custom_python`, but the Python classes stay hand-written.

**artemis-data-svc.** After dep bump:

```python
# artemis-data-svc/src/app/constants/metric_constants.py  (hand-written glue, ~40 lines)
from artemis_metric_catalog import ALL_METRICS, COMPUTE_CLASS_HINTS
from app.metrics import (
    Fees, TVL, DAU, Revenue, Price, Coingecko, BAM, NFT, Retention,
    Equities, Developer, DEXVolumes, MetricTransform,
)

COMPUTE_CLASSES = {
    "Fees": Fees, "TVL": TVL, "DAU": DAU, "Revenue": Revenue, "Price": Price,
    "Coingecko": Coingecko, "BAM": BAM, "NFT": NFT, "Retention": Retention,
    "Equities": Equities, "Developer": Developer, "DEXVolumes": DEXVolumes,
    "MetricTransform": MetricTransform,
}

def _instantiate(m):
    cls_name = COMPUTE_CLASS_HINTS.get((m.entity_id, m.name.value.lower()),
                                        _default_class_for(m.compute_kind))
    cls = COMPUTE_CLASSES[cls_name]
    return cls.from_catalog(m)          # class-side factory consumes MetricDefinition

NEW_METRICS = {m.name.value: _instantiate(m) for m in ALL_METRICS}
```

The existing 1,170-line `NEW_METRICS` dict shrinks to this adapter. Each compute class gains a `from_catalog(MetricDefinition) -> cls` classmethod — ~10 lines per class, one-time change.

### 6.3 Dep-bump automation

On catalog merge → package publish → bot opens PRs in both backends via a GitHub Action:

- PR title: `chore(catalog): bump artemis-metric-catalog to <new_version>`
- PR body: diff of `ALL_METRICS` entries added/removed/changed, linked to source catalog PR.
- CI runs: tests, `makemigrations --check --dry-run` (for gokustats), pre-commit.
- If gokustats detects new enum values, runs `makemigrations` and commits the migration back to the PR.
- Auto-merge label attached; merges on CI green.

Rollback: revert the catalog PR in dbt → auto-generates revert dep-bump PRs downstream.

---

## 7. Runtime data flow

```
   Blockchain ingestion (Flipside / Goldsky / Dune)
              │
              ▼
   RAW (views, provider-portable)
              │
              ▼
   BRONZE (per-chain, incremental, clustered)
              │
              ▼
   GOLD (unified cross-chain views)
     GOLD.EVM.FACT_EVM_TRANSACTIONS
     GOLD.EVM.FACT_EVM_BLOCKS
     GOLD.EVM.FACT_EVM_DECODED_EVENTS
     GOLD.EVM.FACT_EVM_TOKEN_TRANSFERS
     GOLD.SVM.FACT_SVM_TRANSACTIONS
     GOLD.SVM.FACT_SVM_TOKEN_TRANSFERS
              │
              ▼  generate_fact() reads catalog/*.yml at dbt compile time
   TRANSFORM (per-entity narrow incremental facts)
     fact_stable_fundamental_metrics
     fact_aave_positions, fact_aave_positions_by_chain, fact_aave_flashloans, …
     fact_usdc_transfers (UNION of EVM + SVM)
              │
              ▼  generate_ez_metrics() reads catalog/*.yml at dbt compile time
   EZ-METRICS (per-entity wide incremental merges)
     RESULTS.EZ_METRICS.EZ_STABLE_METRICS
     RESULTS.EZ_METRICS.EZ_AAVE_METRICS, _BY_CHAIN, _BY_TOKEN, _BY_VERSION
     RESULTS.EZ_METRICS.EZ_USDC_METRICS, _BY_CHAIN
              │
              ▼
   Django datahub.fetch_ez_metric(entity, metric, dimension)
     → "SELECT date, {metric_name} AS val FROM {table}"  (unchanged from today)
     → validates metric_name against artemis-metric-catalog at import time
              │
              ▼
   Postgres core_catalogcache (denormalized, cached timeseries)
              │
              ▼
   FastAPI /v2/asset/{id}/metric/{name}
     → NEW_METRICS[name].calculate_assets(...)
     → dispatches to compute class resolved from catalog
              │
              ▼
   Frontend / terminal / API consumers
```

The legacy API contract (`SELECT {metric_name} FROM ez_metrics`) survives. The only runtime difference is that `MetricNames` and `NEW_METRICS` are populated from the catalog package rather than hand-maintained — a transparent change to consumers.

---

## 8. Rollout plan

### Phase 0 — Scaffolding (weeks 1–3)

No production changes. Entirely infrastructure.

**Deliverables:**

- `catalog/_schema/catalog.schema.json` — JSON schema for catalog YAML validation.
- `dbt/nextgen_dbt/macros/generate_fact.sql` — compile-time SQL generator reading catalog YAML.
- `dbt/nextgen_dbt/macros/generate_ez_metrics.sql` — compile-time wide-view generator with topological expression ordering.
- `dbt/nextgen_dbt/macros/generate_fact_by_dimension.sql` — dimensional variant of `generate_fact`.
- `scripts/build_metric_catalog.py` — Python catalog parser, inheritance resolver, and package builder.
- `artemis-metric-catalog` package scaffolding + CI publish pipeline (GitHub Actions + internal PyPI).
- `.github/workflows/catalog-publish.yml` — triggers on `catalog/**` changes.
- `.github/workflows/catalog-dep-bump.yml` — opens downstream PRs.
- Legacy-parity harness CLI: `scripts/parity_check.py --entity <id> --window 90d`.
- Catalog authoring docs: `catalog/README.md`, `catalog/_examples/*.yml`.

**Gate to Phase 1:** all scaffolding lands in dbt `main`; a noop catalog file generates a noop model successfully; parity harness runs (on a mock entity) and produces a report.

### Phase 1 — stable (weeks 4–5)

**Unblocks PR 3810.** Alex rewrites `ez_stable_metrics` as `catalog/chains/stable.yml`.

- Author `catalog/chains/stable.yml` (see §4.5.1).
- Author `catalog/_shared/chain_fundamentals.yml` + `catalog/_shared/market_data.yml`.
- Run `dbt run -s +ez_stable_metrics --target dev_<username>` → confirms generation works.
- No legacy comparison (stable has no legacy counterpart) — validate by inspection + sanity checks (row counts, price correlation against CoinGecko).
- Merge → package publishes → downstream PRs merge → stable metrics live.

**Gate to Phase 2:** stable serves production traffic via catalog-generated model for one week without incident.

### Phase 2 — First legacy migration: `ethereum` + address labels activation (weeks 6–8)

Choose a legacy chain with well-understood metrics and run parity. Also activate the address-labels integration (§4.6) since Ethereum is the first entity with non-trivial label use.

- Author `catalog/chains/ethereum.yml` including beacon_staking, eip1559_burn, mev bundles.
- Author `catalog/_dimensions/dim_addresses.yml` pointing at `CORE.DOMAIN.dim_addresses` (Foxxed output from [PR #3430](https://github.com/Artemis-xyz/dbt/pull/3430)).
- Activate `label_join:` and `where:` support in `generate_fact` / `generate_ez_metrics` macros (scaffolded in Phase 0, dormant until now).
- Migrate legacy `ez_ethereum_metrics_by_address_with_labels` into catalog `by_address_with_labels` dimension.
- Build out `dim_ethereum_validators` if needed.
- Run parity harness: `scripts/parity_check.py --entity ethereum --window 90d` covering TOTAL + `by_label` + `by_address_with_labels` outputs.
- Target: ≥99.9% row+column match against `PC_DBT_DB.PROD.ez_ethereum_metrics` and its dimensional variants.
- Any column below threshold → investigate, fix, or add to per-column allowlist with written rationale.
- Dual-run for one week: legacy `ez_ethereum_metrics*` and catalog equivalents in parallel, comparing outputs.
- Cut over by deleting legacy `ez_ethereum_metrics*.sql` files — catalog-generated replaces them at the same Snowflake locations.

**Gate to Phase 3:** one legacy chain migrated cleanly with ≥99.9% parity, address-labels integration proven end-to-end, and one week of production stability.

### Phase 3 — First protocol: `aave` (weeks 9–12)

Proves the `deployed_on` + `contracts_dim` + `default_dimensions` pattern.

- Author `catalog/protocols/aave.yml` (see §4.5.2).
- Author `catalog/_shared/lending_protocol.yml`.
- Migrate `dim_aave_contracts` into catalog format.
- Parity against legacy `ez_aave_metrics`, `ez_aave_metrics_by_chain`, `ez_aave_metrics_by_token`, `ez_aave_metrics_by_version`.
- Known-delta allowlist for floating-point rounding on multi-chain sums.

**Gate to Phase 4:** multi-dimensional protocol migration proven at parity.

### Phase 4 — First cross-VM stablecoin: `usdc` (weeks 13–15)

Proves the `issued_on.{evm,svm}` UNION fact generation.

- Author `catalog/stablecoins/usdc.yml` (see §4.5.3).
- Author `catalog/_shared/stablecoin_issuer.yml`.
- Cross-VM parity: legacy `ez_usdc_metrics` + `ez_usdc_metrics_by_chain`.
- Validates that `fact_svm_token_transfers` + `fact_evm_token_transfers` union mechanics produce the same totals as legacy's per-VM hand-rolled models.

### Phase 5+ — Systematic migration (months 4+)

Target: 4-6 entities per sprint.

- Bulk-author catalog files for next-highest-traffic legacy models (uniswap, compound, lido, solana L1, arbitrum, optimism, base).
- Legacy ez_*.sql deletions happen in same PR as catalog migration for each entity.
- Continue to block any new hand-written `ez_*_metrics.sql` — CI rule enforces.

**End-state:** 520 legacy models collapsed to ~50 catalog files + ~8 shared bundles over 2-3 quarters. Legacy `ez_*_metrics.sql` files deleted. `gokustats/artemis/catalog/metric.py` reduced to the 30-line adapter. `metric_constants.py` reduced to the 40-line adapter.

---

## 9. CI gates

On every catalog PR in the dbt repo:

1. **JSON-schema validation.** Every YAML validates against `catalog.schema.json`. Missing required fields, unknown fields, wrong types, unknown `compute.kind` values → fail.
2. **Reference resolution.** Every `sources[*].ref` resolves to a real dbt model in `nextgen_dbt/`; every `contracts_dim` has a corresponding `_dimensions/dim_*.yml`; every chain in `deployed_on` / `issued_on` has a corresponding `catalog/chains/*.yml`.
3. **Inheritance validity.** Every `inherits:` entry exists as a bundle; required sources in inherited bundles exist in the entity's `sources:` section.
4. **Metric uniqueness.** No duplicate `(entity_id, metric_name, dimension)` tuples across the resolved `ALL_METRICS`.
5. **Topological orderability.** Expressions and equivalents form a DAG; no cycles. `expression:` references are all previously-declared metrics.
6. **Generation determinism.** `scripts/build_metric_catalog.py` + `dbt compile` produce identical output on two runs. CI runs the generator twice and diffs; non-deterministic output fails.
7. **Generated files up-to-date.** `git diff --exit-code` after regeneration. Hand-edits to generated `.sql`/`.yml`/`.py` files fail the build.
8. **dbt parse + compile.** Generated SQL parses and compiles against Snowflake dialect.
9. **Compute-class resolvability.** Every metric's resolved compute class exists in `artemis-data-svc`'s `COMPUTE_CLASSES` dict (checked at catalog CI via package introspection).
10. **custom_python usage budget.** Per-entity count of `compute.kind: custom_python` metrics. >10% → CI warns (not fails) and requires a human maintainer sign-off comment.
11. **No legacy-pattern new files.** CI rejects new `*.sql` files under `nextgen_dbt/models/metrics/` and `nextgen_dbt/models/transform/` that aren't the thin 3-line generated wrappers. Exceptions require an allowlist entry with rationale.

On downstream dep-bump PRs (gokustats-back-end, artemis-data-svc):

- Tests pass.
- For gokustats: `makemigrations --check --dry-run`; if migration needed, generate and commit.
- Package version matches across both backends.

---

## 10. Legacy parity harness

`scripts/parity_check.py --entity <id> --window <days>`:

1. Identifies the legacy counterpart (`PC_DBT_DB.PROD.ez_<id>_metrics`) if it exists.
2. Runs the catalog-generated model against a dev schema (e.g., `DEV_AKHIL.EZ_METRICS.EZ_<ID>_METRICS`).
3. Full-outer joins legacy and nextgen on `date`.
4. Column-by-column comparison with tolerances:
   - Integer columns: exact match or flagged.
   - Floating-point columns: `abs(legacy - nextgen) / nullif(legacy, 0) < 0.001` (0.1%) or flagged.
   - Null equivalence: both null or both non-null; discrepancy flagged.
5. Outputs a report:
   - Row count: legacy N, nextgen M, intersection K.
   - Per-column match rate: `<column>: 100.00%` or `<column>: 99.87% (123 mismatches)`.
   - Mismatch samples (first 10 rows per problem column with both values).
6. Accepts a per-entity allowlist (`parity_allowlist/<entity_id>.yml`) for known-delta columns with written rationale.
7. Threshold: ≥99.9% row+column match. Below threshold → fail; above → pass.

Parity harness runs in dbt CI on any catalog change that touches an entity with a legacy counterpart.

---

## 11. Risks & mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| **dbt macro complexity** — generating 50-column wide SELECT with topologically-ordered expressions is hard Jinja. | Generator bugs cause production data corruption. | Unit tests on `generate_fact` / `generate_ez_metrics` with fixture catalogs. Parity harness catches regressions. `on_schema_change=append_new_columns` prevents silent column drops. |
| **custom_python escape hatch abuse.** | Catalog becomes decorative YAML over hand-maintained Python. | Per-entity usage budget + CI warning. Quarterly review of `custom_python` count per entity. If a kind repeats 3+ times as custom_python, promote it to a first-class `kind`. |
| **Inheritance drift across bundles.** | Changes to `chain_fundamentals` silently affect every inheriting chain. | Bundle changes require a parity-harness run for every inheriting entity before merge. Bundle versioning considered for Phase 5+. |
| **Generated files diverge from source.** | Developers hand-edit generated SQL under deadline pressure. | CI `git diff --exit-code` fails the build. Generated files get a prominent `# DO NOT EDIT` header + git pre-commit hook that rejects edits to generated paths. |
| **Package version skew between backends.** | Gokustats on catalog v1.2.3, artemis-data-svc on v1.1.0 → `MetricNames` mismatch at runtime. | CI asserts both backends are on the same catalog version. Dagster deploy gate blocks if skew detected. |
| **Django migration explosion.** | Every catalog bump generates a migration; migrations pile up. | Squash migrations quarterly. `MetricNames` changes are additive (only `append_new_columns`); renames or deletes require a manual migration with data-preserving logic. |
| **Parity harness flakiness on float columns.** | 99.9% threshold trips on legitimate rounding. | Per-column tolerance + per-entity allowlist with rationale. Allowlist entries require code review. |
| **Alex feels blocked by 3810 rejection.** | Social friction, slower stable launch. | Pair Alex on Phase 0 scaffolding so he becomes the first catalog author. Stable catalog PR is his work product, not a replacement. |
| **Data scientists resist writing YAML.** | Catalog authorship bottlenecks on data platform. | Good catalog authoring docs + examples + template generator (`scripts/new_catalog_entity.py <kind> <id>`). Pair on the first few authoring sessions. |

---

## 12. Out of scope (deferred)

- **dbt Semantic Layer / MetricFlow migration.** Catalog schema maps cleanly but adoption is a separate decision.
- **Per-chain Snowflake warehouse tuning.** Catalog declares `snowflake_warehouse` via config hints; sizing decisions remain operational.
- **Real-time / streaming metrics.** Catalog assumes daily grain + batch dbt runs. Streaming integration deferred.
- **Metric versioning / historical recomputation.** If a metric definition changes (e.g., DAU excludes bots), historical values change. Version tagging + historical snapshots deferred; near-term policy is "recompute from current definition."
- **UI-driven catalog authoring.** All editing via YAML + git. A web UI on top could come later but is not Phase 1-5 scope.
- **Semantic search over catalog.** Once ALL_METRICS is centralized, vectorized search over methodology/descriptions becomes possible. Defer.
- **Labeling pipeline (CORE.DISCOVERY + Foxxed).** Shipped separately in [PR #3430](https://github.com/Artemis-xyz/dbt/pull/3430). The catalog consumes `CORE.DOMAIN.dim_addresses` as a dimension registry but does not own discovery evidence, Foxxed resolution, or label schema evolution.
- **Point-in-time label resolution.** Catalog uses current labels (`is_current = true` in SCD2). Time-travelling labels ("what was this address's label on 2025-06-01?") deferred — adds historical-accuracy complexity that Phase 1-5 doesn't need.

---

## 13. Open questions (to resolve during implementation)

1. **Bundle versioning.** When `chain_fundamentals.yml` changes, every inheriting chain's metrics update silently. Do we pin bundle versions per entity, or require bundle-change PRs to list affected entities and run parity for each? Lean toward requiring parity-for-all-inheritors as a CI gate; revisit if it slows shared-bundle iteration.
2. **Default `compute_class` per `compute.kind`.** If `compute.kind: defillama` always dispatches to `TVL` or `Fees` depending on `field`, we need a mapping table. Where does it live — in the package, in a catalog-level config file, or inferred per-metric? Proposed: `_schema/compute_kind_defaults.yml` in the catalog.
3. **Handling metrics with no dbt TRANSFORM.** Metrics with `compute.kind: defillama` / `coingecko` / `bam` don't produce a column in `ez_metrics` at all — they're computed at API-request time from external sources. Do they appear in the generated `ez_metrics.sql`? Proposed: no. Those metrics are registered in the catalog + surfaced via `NEW_METRICS`, but never materialized as an ez_metrics column. The wide ez_metrics view only contains `compute.kind ∈ {dbt_sql, expression, equivalent_to, alias_of, ratio, aggregation, moving_average, volatility, pct_change}` columns.
4. **`by_dimension` for non-dbt_sql metrics.** A metric with `compute.kind: defillama` can still be dimensional (e.g., Aave TVL by chain from DeFiLlama). How does the catalog + generator handle this? Proposed: the DeFiLlama compute class accepts a `dimension` argument; the catalog declares `dimensions:` as usual; the generator wires up dispatch.
5. **Retry/caching semantics for external-source metrics.** Catalog declares `compute.kind: coingecko` — does the runtime decide live vs cached? Proposed: yes, the compute class chooses; the catalog is source-of-truth for what the metric is, not for freshness/caching policy.
6. **Python package distribution to Dagster jobs.** Dagster orchestrates dbt runs; does it need the catalog package too, or only the backends? Proposed: Dagster reads the catalog YAML directly from the dbt repo's checked-in path (which it already has access to), so the Python package is consumer-only (backends).
7. **Default label confidence threshold.** §4.6.4 proposes ≥0.8 by default, per-entity override allowed. Is this the right bar, or should it be per-metric? Proposed: per-entity is sufficient for Phase 2; revisit if ethereum label parity fails with ≥0.8 or if low-confidence labels produce meaningful deltas vs legacy.
8. **Label-filtered metric naming convention.** `human_dau` vs `dau_ex_bots` vs `dau_excluding_bots` — needs a convention enforced in schema or style guide. Proposed: `<base>_<label_modifier>` where `label_modifier` is a short positive descriptor (`human_dau`, `mev_fees`, `dex_volume`).

---

## 14. Appendix A — Compute-kinds audit (current state)

Full audit results from 2026-04-20, sampled across `artemis-data-svc/src/app/metrics/` + `artemis-data-svc/src/app/constants/metric_constants.py` + `gokustats-back-end/artemis/catalog/metric.py` + `gokustats-back-end/artemis/catalog/adapters/`.

**13 enumerable compute kinds covering ~92% of ~200 metrics:**

| Kind | # metrics | Notes |
|---|---|---|
| ez_metrics_column | ~80+ | Default path; reads Snowflake EZ_METRICS |
| coingecko (live or cached) | ~60 | Price, MC, FDMC, ATH, 24H_VOLUME, volatility bases |
| intrinio | ~20 | Equities fundamentals (PE, PB, dividends) |
| defillama | ~6 | TVL, fees, DEX volumes (live API) |
| bam_datahub | ~10 | DAU, gas fees, daily txns |
| postgres_direct | ~10 | NFT floor prices, chain-level retention |
| duckdb_federated | ~2 | App-level retention |
| ratio | ~30 | FDMC_REVENUE_RATIO, MC_FEES_RATIO, etc. |
| aggregation | ~30 | L7_FEES, L30_DAU (time-window aggregation) |
| moving_average | ~30 | L7_DAU_AVG, L30_REVENUE_AVG |
| volatility | ~8 | 30D_ANN_VOL, 90D_ANN_VOL, etc. |
| pct_change | ~10 | PRICE_CHG_24H_PCT, etc. |
| catalog_cache | ~5 | Read from Postgres `core_catalogcache` |

**~8-10 one-off paths in long tail (<5% of metrics), handled via `custom_python`:**

- `adapters/defi.py:22` — CoinGecko defi market cap via ScraperAPI HTTP request
- `adapters/total.py` — greed_fear_index, request_mc_data (direct HTTP)
- `adapters/altcoin.py` — non-standard Snowflake query aggregating coingecko_id market caps
- `adapters/outerlands.py` — custom fact table query
- `metrics/price_metric.py:30` — equity prefix ("eq-") branching between CoingeckoClient and EquitiesClient
- `metrics/retention_metric.py:23` — DuckDB/Postgres split based on entity granularity

**Verdict:** unified catalog with closed-set `compute.kind:` discriminators is viable. Long tail absorbed by `custom_python` + per-entity usage budget.

---

## 15. Appendix B — File inventory

### Files created (Phase 0)

- `dbt/nextgen_dbt/metrics/catalog/_schema/catalog.schema.json`
- `dbt/nextgen_dbt/metrics/catalog/_schema/compute_kind_defaults.yml`
- `dbt/nextgen_dbt/metrics/catalog/_shared/chain_fundamentals.yml`
- `dbt/nextgen_dbt/metrics/catalog/_shared/market_data.yml`
- `dbt/nextgen_dbt/metrics/catalog/_shared/lending_protocol.yml`
- `dbt/nextgen_dbt/metrics/catalog/_shared/stablecoin_issuer.yml`
- `dbt/nextgen_dbt/macros/generate_fact.sql`
- `dbt/nextgen_dbt/macros/generate_ez_metrics.sql`
- `dbt/nextgen_dbt/macros/generate_fact_by_dimension.sql`
- `dbt/nextgen_dbt/macros/validate_catalog.sql`
- `dbt/scripts/build_metric_catalog.py`
- `dbt/scripts/parity_check.py`
- `dbt/scripts/new_catalog_entity.py`
- `dbt/.github/workflows/catalog-publish.yml`
- `dbt/.github/workflows/catalog-dep-bump.yml`
- `artemis-metric-catalog/` package scaffolding

### Files modified (Phase 2+, once per cutover)

- Delete: `dbt/models/projects/<entity>/core/ez_<entity>_metrics.sql` and `*_by_*.sql` siblings
- Reduce: `gokustats-back-end/artemis/catalog/metric.py` (10,740 → ~30 lines)
- Reduce: `artemis-data-svc/src/app/constants/metric_constants.py` (1,170 → ~40 lines)
- Replace: `gokustats-back-end/artemis/core/models.py` `MetricNames` definition with import from package

### Files unchanged

- FastAPI compute classes (`app/metrics/*.py`) — add `from_catalog()` classmethod (~10 lines each), otherwise unchanged
- Django adapter custom fetchers (Flipside, ScraperAPI, etc.) — catalog describes them via `custom_python`; Python unchanged
- Dagster orchestration — reads catalog YAML from dbt repo path
- Snowflake RBAC / warehouse sizing

---

**End of spec.**
