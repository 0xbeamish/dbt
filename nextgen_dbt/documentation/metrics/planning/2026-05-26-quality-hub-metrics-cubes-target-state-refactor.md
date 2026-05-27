# Quality Hub and Metrics Cubes Target-State Refactor Plan

**Date:** 2026-05-26
**Status:** Accepted; implementation slice landed in PR #5176 branch
**Owner:** Data platform / metrics maintainers
**Primary follow-up artifact:** GitHub parent issue in `Artemis-xyz/dbt`

## Executive Summary

This plan locks the target state for the nextgen metrics cube layer and the
Quality Hub comparison layer.

The core decision is:

1. **Metrics cubes stay wide.** They are compute assets, optimized for fixed
   grains, backfills, and grouped calculation of related measures.
2. **Quality Hub canonical storage becomes long.** It stores normalized metric
   observations across sources as rows: aggregate keys, metric, metric type,
   source, unit, value, and metadata.
3. **Quality Hub wide tables become serving views.** The screenshot-style grid
   and operator diff cards are derived from the long canonical observations.
4. **Stablecoin product-serving adapters are a sibling track.** The current
   stablecoin final presentation layer is wide and product-facing. It should be
   replaced, where needed, by metrics-cube-backed compatibility adapters, not by
   Quality Hub.
5. **A lightweight semantic config is required.** QH needs a declarative mapping
   layer for `metric`, `metric_type`, `source`, `series_label`, source extraction
   notes, units, and diff eligibility. Full consolidation with existing parity and
   threshold configs is a follow-up after the first implementation lands.

The initial execution was docs-only: add this plan, add the ADR, link both from
the metrics docs, commit, and file the parent GitHub issue.

~~The first implementation slice builds on that planning commit by adding the
canonical QH observation path while preserving existing compatibility models:~~

- `dim_quality_hub_metric_series`
- `agg_quality_hub_metric_observations`
- `vw_quality_hub_metric_pairwise_diffs`
- `vw_quality_hub_metric_grid`

**2026-05-26 implementation update:** the branch moved past additive
coexistence. The old `agg_comparison_*`, `vw_comparison_*`, external-peg
summary, shared summary, and migration-validation compatibility assets are now
retired. The canonical path is the storage contract; frontend/API consumers must
adapt to `agg_quality_hub_metric_observations` or views derived from it.

Implementation update: the same PR now also renames transfer metric cube
columns from `_raw` / `_scrubbed` to `_observed` / `_filtered`, updates direct
downstream dbt consumers, and derives active EVM daily chainless protocol/symbol
rollups from chain-bearing cubes with contributing-chain provenance metadata.
The inline source adapter may still use bridge labels such as `nextgen_raw` and
`nextgen_scrubbed` as mapping keys; canonical QH rows expose
`metric_type=observed|filtered` and
`series_label=nextgen_observed|nextgen_filtered`. The retired QH compatibility
views are no longer dbt-managed serving assets.

**2026-05-26 DefiLlama implementation update:** DefiLlama is wired into the
canonical QH observation path as external-only Ethereum chain-grain `defi`
observations for `tvl` and `dex_volume`. This uses
`LEGACY_PROD.agg_defillama_chain_fees_rev_tvl_dex_vol_gold`. It is deliberately
not wired as a stablecoin supply comparator because the available main-branch
source is chain-grain DeFi TVL/DEX volume, not contract-grain stablecoin supply.

## Goals

- Ratify the metrics cube layer so chain backfills can continue without waiting
  for QH redesign.
- Define a minimal, robust QH data model that can compare metrics across
  domains and sources without exploding the number of assets.
- Make the QH frontend/API contract clear: charts read long observations, grids
  read derived wide serving views, and diffs read derived pairwise comparison
  views.
- Preserve current stablecoin product outputs through a separate compatibility
  adapter plan where required.
- Produce a durable implementation artifact for future working sessions and
  agent teams.

## Non-Goals For The First Implementation

- Do not physically rewrite metrics cubes into long form.
- Do not replace stablecoin public/dashboard presentation tables in the first QH
  refactor PR.
- Do not fully consolidate `metrics_parity_index.yml`,
  `validation_thresholds.yml`, `metric_catalog_seed.csv`, and QH config in the
  first implementation. Create the QH semantic config now, then consolidate
  after the target shape proves out.
- Do not restore the old QH compatibility layer in this implementation. The
  cleanup is intentionally breaking for consumers that still read retired
  `agg_comparison_*` or `vw_comparison_*` assets directly.

## Current State

### Metrics Cubes

The nextgen metrics cube layer is already close to the desired shape.

Transfer-side cubes are wide at fixed grains. They emit multiple measures in the
same row, including paired methodology flavors such as:

- `transfer_volume_usd_observed`
- `transfer_volume_usd_filtered`
- `transfer_count_observed`
- `transfer_count_filtered`
- `unique_senders_observed`
- `unique_senders_filtered`

The physical transfer suffixes are now:

- `observed`: all observed in-scope transfer rows in the cube universe, with no
  additional methodology filter.
- `filtered`: the ratified filtered metric row set. Today this maps to
  `amount_usd_legacy > 0`, with mint/burn excluded when transfer type is
  collapsed out of the grain.

The previous `_raw` and `_scrubbed` physical column names are retired from the
metrics cube layer in favor of `_observed` and `_filtered`. Existing QH
compatibility surfaces may retain legacy source labels while they bridge the
frontend/API migration; the canonical QH semantic config maps those rows into
the `observed` / `filtered` taxonomy.

Deployment note: this is a physical contract rename for transfer cubes. Existing
Snowflake targets need a coordinated schema reset or full refresh/manual column
cleanup so retired `_raw` / `_scrubbed` columns do not linger beside the new
`_observed` / `_filtered` columns. Metrics cubes are configured with
`on_schema_change=fail`, so any deployed table that still has the retired schema
will stop the incremental run until the schema reset or restatement is completed.

Supply-side cubes are also wide but use a clearer component-enumeration shape:

- `total_supply_usd`, `total_supply_native`, `total_holders`
- `bridged_supply_usd`, `bridged_supply_native`, `bridged_holders`
- `treasury_supply_usd`, `treasury_supply_native`, `treasury_holders`
- `premint_supply_usd`, `premint_supply_native`, `premint_holders`
- `peg_stability_supply_usd`, `peg_stability_supply_native`,
  `peg_stability_holders`
- `wrap_mint_supply_usd`, `wrap_mint_supply_native`, `wrap_mint_holders`

Circulating supply and circulating holders are derived as:

```sql
total - bridged - treasury - premint - peg_stability - wrap_mint
```

This shape should remain. Adding a new supply component is a schema migration,
but that is acceptable at the cube layer because the component is a new
first-class measure with its own semantics, tests, docs, and backfill needs.

Incremental strategy remains `delete+insert` by default. Historical corrections
should use scoped restatement by affected chain/date/contract windows whenever
the metric hash and schema remain stable. Gated full refresh is reserved for
grain, hash, or schema resets, or for broad restatement where scoped rebuilds
would be less reliable than replacing the affected cube.

### Quality Hub

Pre-refactor QH mixed two concepts:

- Per-metric comparison views already emit long rows:
  `block_date, chain, contract_address, metric, source, value, thresholds,
  status`.
- `agg_comparison_chain_contract_date` pivots those long rows into a wide
  diff/status SSOT with columns like `legacy_value`,
  `nextgen_scrubbed_value`, `nextgen_raw_value`, and `external_value`.

That wide shape was useful for the old grid and operator cards, but it should
not be the canonical storage model. It couples QH storage to a fixed source
list and makes sparse source coverage awkward.

### Stablecoin Final Presentation Layer

The legacy stablecoin final presentation layer is broad and wide. Important
surfaces include:

- `agg_daily_stablecoin_breakdown_with_labels_silver`
- `ez_stablecoin_metrics_by_address`
- `ez_stablecoin_metrics`
- `ez_stablecoin_metrics_by_category_and_chain`
- daily, weekly, and monthly `agg_*_stablecoin_breakdown_datahub` tables
- `dim_stablecoin_table_breakdown` and its precomputed table
- stablecoin tiles, custom charts, and many token/project `ez_*_metrics`

The address-labeled base surface is effectively:

```text
date
chain
contract_address
symbol
address
labels and application/category columns
stablecoin_transfer_volume
stablecoin_daily_txns
artemis_stablecoin_transfer_volume
artemis_stablecoin_daily_txns
p2p_stablecoin_transfer_volume
p2p_stablecoin_daily_txns
stablecoin_supply
```

This is not QH-shaped. It is a product-serving layer. Replacing it should be a
separate adapter track downstream of ratified metrics cubes.

## Target Architecture

### Layer Responsibilities

| Layer | Physical shape | Responsibility |
|---|---|---|
| Metrics cubes | Wide | Compute related measures at fixed grains. Support backfills and chain rollout. |
| QH canonical observations | Long | Normalize source values into one semantic taxonomy. |
| QH pairwise diffs | Long edge table or view | Compare eligible observation series by key and metric. |
| QH grid serving view | Wide view | Serve screenshot-style side-by-side source columns. |
| Stablecoin product adapters | Wide | Preserve product/dashboard table contracts while sourcing from cubes. |

The critical discipline is that QH does not become the stablecoin product
serving layer, and the stablecoin adapter does not become the comparison system.

### Chain Rollout And Chainless Rollups

Chain-bearing metrics are the canonical physical assets for rollout and
backfill. New chain rollout, including Arbitrum, should start from chain-bearing
daily/weekly/monthly cubes so each metric is computed at the grain where chain
scope is explicit and operationally restatable.

Chainless or cross-chain outputs should be derived rollups or caches over
chain-bearing tiers unless there is a documented reason to compute directly from
the upstream facts. They should not silently discard chain provenance when
`chain` is collapsed out of the grain.

Any chainless or cross-chain rollup must expose these metadata fields:

| Field | Purpose |
|---|---|
| `contributing_chains` | Ordered array of readable chain names contributing to the row. |
| `contributing_chain_count` | Count of distinct contributing chains. |
| `chain_scope_label` | Stable human-readable scope label, for example `all_enabled_evm_chains` or `ethereum_arbitrum_base`. |
| `chain_scope_hash` | Stable hash of the ordered contributing-chain set for joins, audit, and cache invalidation. |

Derived chainless views may compute these fields at query time with
`array_agg(distinct chain) within group (order by chain)` over the contributing
chain-bearing rows. Cached chainless cubes should materialize the same fields.

Distinct metrics at chainless grains keep their existing names, such as
`unique_senders`, but docs must state the identity semantics explicitly:
the distinct identity is chain-scoped, effectively `distinct (chain, address)`,
not person, wallet-owner, or cross-chain entity resolution.

PR #5176 implements this metadata for the active EVM daily chainless transfer
protocol and symbol rollups and applies the same contract to the disabled
weekly/monthly chainless symbol/protocol siblings so they are not re-enabled
without chain provenance. For non-additive distinct counts, weekly/monthly
chainless rollups either sum already chain-scoped chain-bearing distincts or
recompute `distinct (chain, address)` directly from the labeled view where the
matching chain-bearing rollup does not exist yet.

## Canonical QH Observation Model

### Proposed Model

`CORE.QUALITY_HUB.agg_quality_hub_metric_observations`

### Grain

```text
run_date
block_date
grain_type
aggregate_key_hash
metric
metric_type
source
unit
```

This grain intentionally keeps `source` and `metric_type` split.

Examples:

```text
metric=supply, metric_type=circulating, source=nextgen
metric=supply, metric_type=reported, source=defillama
metric=transfer_volume, metric_type=filtered, source=legacy
metric=transfer_volume, metric_type=observed, source=nextgen
```

### Required Columns

| Column | Purpose |
|---|---|
| `run_date` | QH snapshot date. Enables daily snapshots and reproducible UI reads. |
| `block_date` | Metric date being compared. |
| `grain_type` | One of the canonical aggregate grains, for example `chain_contract`, `chain`, `chain_protocol`, `protocol`, `symbol`, `chain_contract_transfer_type`. |
| `aggregate_key_hash` | Stable hash of the populated aggregate keys for joins and uniqueness. |
| `chain` | Nullable where grain is chainless. Never use sentinel chain values. |
| `contributing_chains` | Optional array for chainless/global rows, sourced from derived chainless rollups when available. |
| `contributing_chain_count` | Optional count paired with `contributing_chains`. |
| `chain_scope_label` | Optional stable label for chainless/global source scope. |
| `chain_scope_hash` | Optional stable hash of the contributing-chain set. |
| `contract_address` | Lowercased when present. Nullable on non-contract grains. |
| `symbol` | Display/grouping key when the natural grain is symbol. |
| `artemis_protocol_id` | Protocol grain key when present. |
| `labeled_transfer_type` | Transfer-type grain key when present. |
| `metric` | Family-level metric name: `supply`, `holders`, `transfer_volume`, `transfer_count`, `dau`, `fees`. |
| `metric_type` | Family-specific methodology/type. |
| `source` | Data source: `legacy`, `nextgen`, `dune`, `defillama`, `coingecko`, etc. |
| `series_label` | Display/query label derived from source and metric type, such as `nextgen_filtered`. |
| `unit` | `usd`, `native`, `count`, or another explicit unit. |
| `value` | Numeric observation value. |
| `source_model` | dbt model or source FQN used to emit the row. |
| `source_extraction_note` | Human-readable extraction note for traceability. |
| `methodology_version` | Stable version string for source methodology. |
| `comparison_group` | Key that controls diff eligibility, for example `supply_usd`. |
| `is_diffable` | Boolean guardrail for pairwise diff generation. |
| `tolerance_relative` | Threshold used when this series participates in comparisons. |
| `tolerance_absolute` | Absolute floor in the row's unit. |
| `direction` | `bidirectional`, `nextgen_below_legacy_only`, or other controlled enum. |
| `parity_status` | Existing parity status vocabulary. |
| `loaded_at` | Timestamp when QH wrote the observation. |

### Aggregate Key Hash

`aggregate_key_hash` should be deterministic and based on `grain_type` plus the
populated natural keys. Do not encode dimensions into sentinel values.

Examples:

```text
chain_contract:
  md5('chain_contract|ethereum|0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48')

chain:
  md5('chain|ethereum')

protocol:
  md5('protocol|tether')

chain_contract_transfer_type:
  md5('chain_contract_transfer_type|ethereum|0xa0...eb48|p2p')
```

The exact implementation can use an existing hash macro if one exists, but the
tuple order must be documented and tested.

## Metric And Type Vocabulary

### Metric

Use family-level metric names:

- `supply`
- `holders`
- `transfer_volume`
- `transfer_count`
- `dau`
- `fees`

Avoid encoding source or methodology into `metric`. For example,
`stablecoin_supply` should become `metric=supply` with a stablecoin domain or
asset-class scope in the model metadata/config, not a separate source-specific
metric name.

### Metric Type

Use family-specific types.

Transfer-side:

- `observed`: full observed nextgen transfer universe.
- `filtered`: filtered methodology intended to compare to legacy all-arm
  semantics.
- `reported`: vendor/external reported value when the vendor methodology is not
  equivalent to observed or filtered.

DAU:

- `observed`
- `filtered`
- `reported` where needed for external/vendor rows

Supply and holders:

- `total`
- `circulating`
- `bridged`
- `treasury`
- `premint`
- `peg_stability`
- `wrap_mint`
- `reported` where needed for vendor rows

Fees:

- `observed` unless a future source introduces a meaningful filtered/reported
  distinction.

### Source

Use source as the system or producer, not the methodology variant.

Examples:

- `legacy`
- `nextgen`
- `dune`
- `defillama`
- `coingecko`

Do not store `nextgen_filtered` as the source. Store:

```text
source=nextgen
metric_type=filtered
series_label=nextgen_filtered
```

### Series Label

`series_label` is derived for frontend/API convenience. Default rule:

```text
series_label = source || '_' || metric_type
```

Examples:

- `nextgen_observed`
- `nextgen_filtered`
- `legacy_filtered`
- `nextgen_total`
- `nextgen_circulating`
- `coingecko_reported`
- `dune_reported`
- `defillama_reported`

The semantic config can override the display label if needed, but the canonical
meaning must remain in `source` and `metric_type`.

## Lightweight Semantic Config

### Required New Config

Create a lightweight QH semantic mapping config during the implementation. The
recommended physical shape is a seed plus a dimension model:

```text
nextgen_dbt/models/quality_hub/seeds/quality_hub_metric_series_seed.csv
nextgen_dbt/models/quality_hub/dim_quality_hub_metric_series.sql
```

The exact path can be adjusted to fit repo conventions, but the config should
live under QH ownership and should not be hidden inside one comparison SQL file.

### Config Columns

| Column | Required | Purpose |
|---|---:|---|
| `series_key` | yes | Stable unique key, for example `supply__circulating__nextgen__usd`. |
| `domain` | yes | `stablecoin` for this phase. Extensible to other domains. |
| `metric` | yes | Family-level metric. |
| `metric_type` | yes | Family-specific type. |
| `source` | yes | Source system. |
| `series_label` | yes | UI/API label. |
| `unit` | yes | Unit of `value`. |
| `grain_type` | yes | Natural QH grain for this series. |
| `source_model` | yes | dbt ref/source/FQN. |
| `source_column` | no | Source column when value is a direct column. |
| `source_extraction_note` | no | Human-readable extraction note. May include prose or a SQL-like expression, but is not executable config. |
| `comparison_group` | yes | Diff eligibility group. |
| `is_diffable` | yes | Whether the series can participate in pairwise diffs. |
| `threshold_key` | yes | Key into validation thresholds. |
| `parity_status` | yes | Existing parity status enum. |
| `methodology_version` | yes | Stable methodology version. |
| `notes` | no | Human traceability. |

### Example Rows

```csv
series_key,domain,metric,metric_type,source,series_label,unit,grain_type,source_model,source_column,source_extraction_note,comparison_group,is_diffable,threshold_key,parity_status,methodology_version,notes
stablecoin__transfer_volume__filtered__nextgen__usd__chain_contract,stablecoin,transfer_volume,filtered,nextgen,nextgen_filtered,usd,chain_contract,agg_daily_evm_transfer_metrics_chain_contract,transfer_volume_usd_filtered,,stablecoin_transfer_volume_usd_chain_contract,true,stablecoin_transfer_volume_chain_token,parity_warn,v1,Legacy all-arm comparable nextgen transfer volume
stablecoin__transfer_volume__observed__nextgen__usd__chain_contract,stablecoin,transfer_volume,observed,nextgen,nextgen_observed,usd,chain_contract,agg_daily_evm_transfer_metrics_chain_contract,transfer_volume_usd_observed,,stablecoin_transfer_volume_usd_chain_contract,true,stablecoin_transfer_volume_chain_token,parity_warn,v1,Full observed nextgen transfer volume
stablecoin__supply__circulating__nextgen__usd__chain_contract,stablecoin,supply,circulating,nextgen,nextgen_circulating,usd,chain_contract,agg_daily_evm_supply_metrics_chain_contract,,total_supply_usd - bridged_supply_usd - treasury_supply_usd - premint_supply_usd - peg_stability_supply_usd - wrap_mint_supply_usd,stablecoin_supply_usd_chain_contract,true,stablecoin_supply,pending_phase_2,v1,Derived circulating supply
stablecoin__supply__total__nextgen__usd__chain_contract,stablecoin,supply,total,nextgen,nextgen_total,usd,chain_contract,agg_daily_evm_supply_metrics_chain_contract,total_supply_usd,,stablecoin_supply_usd_chain_contract,true,stablecoin_supply,pending_phase_2,v1,Full nextgen holder universe
stablecoin__supply__circulating__legacy__usd__chain_contract,stablecoin,supply,circulating,legacy,legacy_circulating,usd,chain_contract,LEGACY_PROD.agg_daily_stablecoin_breakdown_with_labels_silver,stablecoin_supply,sum stablecoin_supply at contract day,stablecoin_supply_usd_chain_contract,true,stablecoin_supply,pending_phase_2,v1,Legacy stablecoin_supply is circulating-style after legacy zeroing
```

The actual implementation may use YAML instead of CSV if that is easier for
macros, but it must be queryable/testable in dbt.

### Relationship To Existing Configs

Do not try to collapse all config surfaces in the first refactor. Instead:

- Reference `contracts/validation_thresholds.yml` for threshold keys and values.
- Reference `contracts/metrics_parity_index.yml` for legacy/nextgen parity
  context and ownership where applicable.
- Reference `models/metrics/seeds/metric_catalog_seed.csv` for metric
  discoverability.
- Use the new QH semantic config as the single source for QH observation series
  construction.

At the end of the work, file or update a GitHub issue to consolidate these
configs based on the delivered implementation.

## Source Mapping By Metric Family

### Transfer Volume

Nextgen:

- Preferred source: `agg_daily_evm_transfer_metrics_chain_contract` where the
  target grain is chain plus contract.
- Observed: `transfer_volume_usd_observed`
- Filtered: `transfer_volume_usd_filtered`

Legacy:

- Legacy all-arm facts for filtered comparable rows.
- Legacy source rows should map to `metric_type=filtered`, not
  `metric_type=observed`.

External:

- Dune and DefiLlama should map to `metric_type=reported` unless the source
  methodology is explicitly matched to observed or filtered.

### Transfer Count

Nextgen:

- Observed: `transfer_count_observed`
- Filtered: `transfer_count_filtered`

Legacy:

- Legacy daily txns or equivalent all-arm transfer count maps to
  `metric_type=filtered`.

### DAU

Nextgen:

- Observed: `unique_senders_observed`
- Filtered: `unique_senders_filtered`

Legacy:

- Legacy distinct sender count maps to `metric_type=filtered`.

DAU is non-additive. It must be sourced from a cube whose grain computes the
distinct count correctly for the target aggregate key. Do not sum contract-level
DAU to produce chain-level DAU.

### Supply

Nextgen:

- Total: `total_supply_usd`
- Circulating: `total_supply_usd - bridged - treasury - premint - peg_stability
  - wrap_mint`
- Components: direct component columns.

Legacy:

- Legacy `stablecoin_supply` maps to `metric_type=circulating`, because legacy
  already applies its reserve/zeroing methodology before publishing this value.

External:

- CoinGecko supply observations should map to `metric_type=reported` or
  `metric_type=circulating` only if the config explicitly ratifies that
  methodology. Default to `reported`.
- Dune/DefiLlama should default to `reported` until source semantics are pinned.

### Holders

Nextgen:

- Total: `total_holders`
- Circulating: `total_holders - bridged_holders - treasury_holders -
  premint_holders - peg_stability_holders - wrap_mint_holders`
- Components: direct component holder columns.

Legacy:

- Legacy tokenholder counts map to `metric_type=circulating` if sourced from the
  legacy supply/holder methodology.

Do not use observed/filtered vocabulary for holders. Holder semantics follow the
supply-side total/circulating/component vocabulary.

### Fees

Nextgen:

- Use the fees cube at the correct chain/date grain.
- Default to `metric_type=observed`.

Legacy:

- Legacy fees map to `metric_type=observed` unless a filtered methodology is
  explicitly identified.

## Pairwise Diff Model

### Proposed View

`CORE.QUALITY_HUB.vw_quality_hub_metric_pairwise_diffs`

This can start as a view. Materialize only if performance requires it.

### Grain

```text
run_date
block_date
grain_type
aggregate_key_hash
metric
comparison_group
left_series_label
right_series_label
```

### Logic

1. Read canonical observations.
2. Filter to `is_diffable = true`.
3. Self-join observations on:
   - `run_date`
   - `block_date`
   - `grain_type`
   - `aggregate_key_hash`
   - `metric`
   - `comparison_group`
   - `unit`
4. Keep one ordering per pair, for example `left.series_label < right.series_label`.
5. Compute:
   - `left_value`
   - `right_value`
   - `abs_diff`
   - `rel_diff = abs(left_value - right_value) / nullif(greatest(abs(left_value), abs(right_value)), 0)`
   - threshold fields
   - status
6. Apply direction logic from the threshold config or semantic config.

### Guardrails

- Never diff different units.
- Never diff different `comparison_group` values.
- Never diff rows with incompatible grain types.
- Do not hardcode only legacy-vs-nextgen pairs. The point of the long canonical
  model is that adding a source creates new eligible pairs automatically where
  the config allows it.
- Do not treat pairwise permutation output as the frontend grid. It is a QA and
  drilldown surface.

## Wide Grid Serving View

### Proposed View

`CORE.QUALITY_HUB.vw_quality_hub_metric_grid`

### Purpose

Serve the screenshot-style comparison grid with source columns side by side.
This view is allowed to be wide because it is a serving surface, not canonical
storage.

### Shape

The grid should pivot `series_label` values into columns. Example columns:

```text
run_date
block_date
chain
contract_address
symbol
metric
unit
value_legacy_circulating
value_nextgen_total
value_nextgen_circulating
value_nextgen_observed
value_nextgen_filtered
value_dune_reported
value_defillama_reported
value_coingecko_reported
worst_pairwise_status
worst_pairwise_rel_diff
worst_pairwise_label
```

The exact column set should be driven by frontend/API requirements. The
important rule is that adding a new source or metric type updates the serving
view, not the canonical observation model.

## Chart Serving Pattern

Charts should read long observations directly.

Typical query:

```sql
select
    block_date,
    series_label,
    value
from CORE.QUALITY_HUB.agg_quality_hub_metric_observations
where run_date = (select max(run_date) from CORE.QUALITY_HUB.agg_quality_hub_metric_observations)
  and grain_type = 'chain_contract'
  and chain = 'ethereum'
  and lower(contract_address) = lower('<contract>')
  and metric = 'supply'
  and unit = 'usd'
order by block_date, series_label;
```

Frontend charts should not need to know whether a series came from a cube,
legacy table, Dune, DefiLlama, or CoinGecko beyond displaying the `series_label`
and optional source metadata.

## Stablecoin Product Adapter Track

### Why It Is Separate

The current stablecoin presentation layer is wide and product-specific. QH is a
comparison system. Conflating them would make QH responsible for dashboards,
public metrics, address labels, table precomputes, and project-level `ez`
outputs.

### Required Adapter Inventory

The sibling track should inventory and decide replacement scope for:

- `ez_stablecoin_metrics_by_address`
- `ez_stablecoin_metrics`
- `ez_stablecoin_metrics_by_category_and_chain`
- daily, weekly, monthly `agg_*_stablecoin_breakdown_datahub`
- `dim_stablecoin_table_breakdown`
- `dim_stablecoin_table_breakdown_precomputed`
- stablecoin tile tables
- stablecoin custom chart models
- token/project `ez_*_metrics` models that call stablecoin metric macros

### Adapter Target

Adapters should remain wide where they are preserving existing product
contracts. They should be sourced from metrics cubes and label dimensions, not
from QH.

Example product-serving columns can remain:

```text
stablecoin_transfer_volume
stablecoin_daily_txns
stablecoin_dau
stablecoin_supply
stablecoin_tokenholder_count
```

The adapter may also add nextgen-specific columns if consumers opt into them,
but compatibility columns should not be renamed until consumer migration is
planned.

## Implementation Phases

### Phase 0: Planning Commit And Parent Issue

Deliverables:

- This planning doc under `nextgen_dbt/documentation/metrics/planning/`.
- ADR under `nextgen_dbt/documentation/decisions/`.
- Cross-links from metrics docs.
- Docs-only commit.
- Parent GitHub issue linking to this plan.

Acceptance:

- No SQL/model behavior changes.
- GitHub issue exists and points to the committed planning doc.
- Issue body includes the semantic config requirement and stablecoin adapter
  sibling track.

### Phase 1: Current-State Inventory And Dependency Lock

Deliverables:

- Inventory current QH models by grain, source, metric, and frontend/API
  consumer.
- Inventory existing QH frontend/API reads if accessible to this repo/team.
- Inventory stablecoin final presentation consumers enough to scope the adapter
  sibling track.

Acceptance:

- Each QH comparison model is classified as one of:
  - direct input to canonical observations
  - superseded by canonical observations
  - standalone pending later grain support
  - out of scope for QH canonicalization
- No implementation ambiguity remains about which models feed v1 canonical
  observations.

### Phase 2: Add QH Semantic Config

Deliverables:

- Add the semantic config seed/YAML and queryable dim model.
- Add tests for uniqueness and accepted values.
- Add docs describing `metric`, `metric_type`, `source`, `series_label`, `unit`,
  `comparison_group`, and `is_diffable`.

Acceptance:

- Every v1 QH series emitted by the canonical observation model has exactly one
  config row.
- No two config rows collide on `series_key`.
- `series_label` is unique within each `metric`, `metric_type`, `source`, `unit`,
  and `grain_type` tuple.

### Phase 3: Build Canonical QH Observations

Deliverables:

- Add `agg_quality_hub_metric_observations`.
- Move source normalization into reusable CTE patterns or macros where helpful.
- Preserve existing QH source semantics while mapping into the new taxonomy.
- Emit v1 rows for existing stablecoin QH metrics.

Acceptance:

- Unique row per canonical observation grain.
- Latest run reproduces existing QH source values for covered metrics.
- Missing sparse sources appear as absent rows, not forced null source columns.
- Existing chain-contract and chain-date QH use cases can be answered from the
  canonical model.

### Phase 4: Build Pairwise Diff View

Deliverables:

- Add pairwise diff view over canonical observations.
- Implement threshold dispatch through the semantic config and existing
  threshold keys.
- Keep current status vocabulary where possible.

Acceptance:

- Existing QH legacy-vs-nextgen statuses are reproducible for stablecoin supply,
  holders, transfer volume, transfer count, and DAU.
- New sources can participate in diffs without adding hardcoded columns, as long
  as config marks them diffable in the same comparison group and unit.

### Phase 5: Build Wide Grid Serving View

Deliverables:

- Add screenshot-style grid view over canonical observations and pairwise diffs.
- Keep the frontend/API column contract explicit.

Acceptance:

- The view can produce the current table layout with side-by-side values.
- The view is clearly documented as serving, not canonical.
- Any fixed source columns in the grid are derived from `series_label`.

### Phase 6: Frontend/API Migration

Deliverables:

- Migrate chart reads to canonical long observations.
- Migrate grid reads to the wide serving view.
- Migrate status/diff reads to the pairwise diff view or grid view, depending on
  the UI component.

Acceptance:

- No frontend/API reader queries retired per-metric QH views directly unless
  explicitly grandfathered.
- Chart code no longer unpivots wide QH tables client-side.
- Source and type labels in the UI come from `series_label` or metadata, not
  hardcoded source-column assumptions.

### Phase 7: Stablecoin Adapter Sibling Work

Deliverables:

- File detailed sub-issues for the stablecoin metrics serving adapter.
- Decide which current wide stablecoin presentation tables need compatibility
  replacement.
- Build adapters only after cube coverage and consumer scope are ratified.

Acceptance:

- QH implementation does not block stablecoin product-serving compatibility
  work.
- Stablecoin adapter work does not require changing QH canonical storage.

### Phase 8: End-State Config Consolidation Follow-Up

At the end of this work, file or update a GitHub issue based on the final
delivered state. This is intentionally deferred until the new QH shape exists.

The follow-up must cover consolidation across:

- `contracts/metrics_parity_index.yml`
- `contracts/validation_thresholds.yml`
- `models/metrics/seeds/metric_catalog_seed.csv`
- new QH semantic mapping config
- relevant `compare_to_legacy` usages where applicable

Goal:

- Remove duplicated source, threshold, parity, and semantic mapping definitions
  once the final QH implementation proves which config fields are truly needed.

## Test Plan

### Config Tests

- `series_key` unique and not null.
- Accepted values for `metric`, `metric_type`, `source`, `unit`, `grain_type`,
  `parity_status`, and `direction`.
- `is_diffable=true` requires non-null `comparison_group`, `unit`, and
  threshold key.
- `source_column` or `source_extraction_note` is populated for traceability.
  `source_extraction_note` is not executable SQL.

### Observation Tests

- Unique combination:
  `run_date, block_date, grain_type, aggregate_key_hash, metric, metric_type,
  source, unit`.
- Not null:
  `run_date`, `block_date`, `grain_type`, `aggregate_key_hash`, `metric`,
  `metric_type`, `source`, `series_label`, `unit`.
- Value sanity:
  - counts are non-negative
  - USD values are non-negative unless a metric explicitly permits negative
    values
  - no future `block_date`
- Latest run has rows for expected v1 metrics and sources.

### Pairwise Diff Tests

- No pair compares different units.
- No pair compares different `comparison_group` values.
- Pair ordering is deterministic and duplicate-free.
- Existing QH statuses are reproduced for a sampled run/date set.
- Missing one side produces an explicit missing/unavailable/info status, not a
  false pass.

### Grid View Tests

- For sampled contracts and dates, grid values match canonical observation rows
  after pivot.
- Worst status fields match pairwise diff rows.
- Sparse external sources produce null grid cells without dropping the row.

### Regression Checks

- If historical comparison assets are still available in Snowflake, compare
  sampled `agg_comparison_chain_contract_date` / `agg_comparison_chain_date`
  outputs to the new canonical observations plus grid view.
- Run `dbt parse`.
- Run targeted `dbt compile` for new QH models and touched schema files.
- Run targeted dbt tests for new config and QH models.

## Backfill And Rerun Guidance

Metrics cubes remain the source of truth for historical recomputation.

- Adding a new supply component means adding cube columns, updating the
  circulating residual expression, and rerunning the affected cube history.
- Adding a new QH source usually means adding config rows and source extraction
  logic, then rerunning QH observations for the affected date window.
- QH observations should support delete-and-insert by `run_date` and affected
  `block_date` window. This keeps the snapshot model simple.
- If historical source values change, rerun the underlying cube/source first,
  then rerun QH observations.
- For chainless/global metrics, rerun the chain-bearing source tier first. Then
  regenerate the derived chainless rollup/cache so `contributing_chains`,
  `contributing_chain_count`, `chain_scope_label`, and `chain_scope_hash` stay
  aligned with the metric values.

Do not solve metrics cube historical recomputation inside QH.

## GitHub Issue Plan

After this planning commit, file a parent issue with this title:

```text
Refactor Quality Hub onto canonical metric observations and metrics-cube-backed serving views
```

The issue body must include:

- Link to this planning doc.
- Link to the ADR.
- Locked decisions:
  - metrics cubes stay wide
  - QH canonical observations are long
  - QH grid is a serving view
  - source and metric type stay split
  - chainless rollups derive from chain-bearing tiers and carry contributing
    chain metadata
  - semantic config is required
  - stablecoin product adapter is a sibling track
- Implementation checklist:
  - inventory current QH model grains and consumers
  - add QH semantic config
  - add canonical observations
  - add pairwise diffs
  - add wide grid serving view
  - migrate FE/API readers
  - file adapter sub-issues
  - file metrics-cube chainless rollup metadata sub-issue
  - file end-state config consolidation follow-up

Sub-issues should be filed after the parent issue is reviewed, not before.

## Acceptance Criteria For The Overall Refactor

- Metrics cubes continue to serve as wide compute assets.
- Chainless/global metrics are backed by chain-bearing tiers or documented
  direct-from-upstream exceptions.
- Chainless/global rollups expose `contributing_chains`,
  `contributing_chain_count`, `chain_scope_label`, and `chain_scope_hash`.
- Chainless distinct metric docs state that identities are chain-scoped
  `distinct (chain, address)` unless an explicit entity-resolution layer is
  introduced.
- QH has exactly one canonical observations table for v1 covered grains.
- QH pairwise diffs are generated from observations, not hardcoded per source
  pair.
- QH grid/table views are derived serving views.
- The frontend can plot lines by `metric` and `series_label`.
- Sparse sources such as Dune, DefiLlama, or CoinGecko can be added without
  changing canonical QH table columns.
- Stablecoin public/dashboard serving adapters are planned separately and do not
  depend on QH storage shape.
- A final follow-up issue exists for config consolidation after implementation.
