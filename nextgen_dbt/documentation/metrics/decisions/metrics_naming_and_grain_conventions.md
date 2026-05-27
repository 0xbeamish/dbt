# Metrics cube naming + grain conventions

Companion to `metrics_tables_overview.md` (the per-cube reference) and `INDEX.md`. This doc captures the convention itself — naming pattern, grain-key vocabulary, and the asset_class verdict — independent of the per-cube inventory.

---

## Naming convention

```
dbt model:        agg_<cadence>_evm_<dim>_metrics_<grain_keys>.sql
Snowflake alias:  <cadence>_<dim>_metrics_<grain_keys>
Snowflake FQN:    METRICS.EVM.<alias>
```

- `<cadence>` ∈ `{daily, weekly, monthly}`
- `<dim>` ∈ `{transfer, supply, fees}` — the **metric family** (what the cube measures)
- `<grain_keys>` = the **partitioning dimensions**, joined by `_` in canonical order

The dbt model retains the `agg_` prefix (dbt type-classification convention: `fact_*` / `vw_*` / `dim_*` / `agg_*`) and the `_evm_` infix (dbt-graph uniqueness across VMs). The Snowflake alias drops both: the schema `METRICS.EVM` already scopes the cube as an aggregation in the EVM VM, so prefix and infix are redundant at the warehouse layer.

---

## Dim-slot vocabulary

| Dim | Meaning | Output measures |
|---|---|---|
| `transfer` | Transfer-event aggregates | `transfer_volume_usd_{raw,scrubbed}`, `transfer_count_{raw,scrubbed}`, `unique_senders_{raw,scrubbed}`, `unique_receivers_{raw,scrubbed}`, `unique_transactions_{raw,scrubbed}`, `mint_volume_usd`, `burn_volume_usd`, `release_volume_usd`, `deposit_volume_usd` (with `_native` siblings where applicable) |
| `supply` | Outstanding-supply snapshots + partition breakdowns | `total_supply_{usd,native}`, partitioned `{bridged,treasury,premint,peg_stability,wrap_mint}_supply_{usd,native}`, `total_holders`, partitioned `{bridged,treasury,premint,peg_stability,wrap_mint}_holders` |
| `fees` | Gas / fee-related aggregates | `fees_{usd,native}`, `{avg,median}_fee_{usd,native}` |

Holders are emitted as columns on the supply cubes (no standalone holders dim cube). Split into a separate dim becomes warranted only when a holders-only consumer surfaces.

---

## Grain-slot vocabulary + canonical order

Closed enumeration of grain keys, in canonical left-to-right order (coarsest → finest):

```
chain → asset_class → symbol → protocol → contract → address → transfer_type
```

| Key | Meaning | Source column |
|---|---|---|
| `chain` | EVM chain slug | `chain` |
| `asset_class` | Token asset class discriminator | `token_asset_class` from `gold_protocol_contracts` |
| `symbol` | Per-symbol cross-chain rollup (`USDC`, `USDT`, …). Collapses contracts that share a symbol across chains. | `token_symbol` |
| `protocol` | Per-issuer cross-chain rollup. Aggregates multiple contracts under one entity (Tether → USDT + XAUT + EURT). | `artemis_protocol_id` |
| `contract` | Per-contract grain (a specific token contract on a specific chain). The finest token-level grain. | `contract_address` |
| `address` | Per-wallet grain (sender / holder address). | `from_address` for transfer cubes; `holder_address` for supply cubes |
| `transfer_type` | Labeled transfer-type cut (`cex_deposit`, `mint`, `burn`, `bridge_lock`, …) | `labeled_transfer_type` |

**Ordering rationale**: physical-hierarchy → asset-axis → entity-axis → contract-axis → actor-axis → action-axis. Reading the name L-to-R decomposes from coarsest grain to finest.

**Rollup axes are mutually-exclusive in current cubes**: `symbol`, `protocol`, and `contract` are alternative rollup axes from the contract grain. No cube has more than one of `symbol` / `protocol` / `contract` in its grain. Their relative order in canonical sort is convention-only since they don't coexist.

**Chainless cubes**: symbol-grain cubes deliberately drop `chain` (cross-chain symbol rollup is the use case). The canonical order still applies to whichever subset of grain keys is present.

---

## Asset_class verdict — selective KEEP

Asset_class is a contract attribute living in `gold_protocol_contracts`. Its treatment depends on whether a cube has a contract-level grain key:

| Cube grain shape | Asset_class treatment | Rationale |
|---|---|---|
| Contains `contract` / `symbol` / `protocol` / `address` (any contract-axis grain key) | **DROP** from grain. Filter moves to source-CTE WHERE clause. Consumers join `gold_protocol_contracts` to recover. | Derivable from contract via the SOR dim. Schema-evolution-free for multi-asset_class future. Symmetric with `contract_type` handling (which is also derived, not in grain). |
| Pure chain-grain (no contract axis) | **KEEP** in grain as explicit dim. Surfaces in cube name. | Chain-level rollup has no contract dim to derive from. Multi-asset_class expansion adds rows (per `(date, chain, asset_class)`) rather than requiring new cubes. |

Affected cubes that keep asset_class as a grain dim:
- `daily_transfer_metrics_chain_asset_class`
- `daily_transfer_metrics_chain_asset_class_transfer_type`
- `daily_supply_metrics_chain_asset_class`
- `daily_fees_metrics_chain_asset_class`

For cubes that drop asset_class, the universe-restriction filter (`WHERE token_asset_class = 'stablecoin'` today) lives in the source CTE. When the universe expands to additional asset_classes, the filter either becomes an environment-aware list pattern (similar to `metrics_enabled_chains()`) or moves out of the cube entirely into a higher-grain filter macro.

---

## _raw / _scrubbed flavor pair convention

Flavor pair is a **column suffix**, NOT a cube-name suffix. Wide-cube design (per `dbt_project.yml` wide-cube cutover ratify) emits paired `_observed` + `_filtered` columns in a single GROUP BY. The cube name itself is flavor-agnostic.

| Column | Meaning |
|---|---|
| `<metric>_raw` | Unfiltered universe (no reserve-address exclusion) |
| `<metric>_scrubbed` | Reserve-address exclusion applied — drops bridges / treasury / peg-stability-mechanism / premint addresses per the `gold_protocol_contracts` × `gold_protocol_contracts_token_relationships` two-filter classification |

The strict-subset invariant holds per cube: `<metric>_scrubbed <= <metric>_raw`. Mutation-resistance tests enforce this.

**Supply cubes** use a different shape (component-enumeration) — total + 4 locked components (bridged_ / treasury_ / premint_ / peg_stability_ / wrap_mint_) × {usd, native, holders}. Circulating is derived at the comparison-view layer as `total - sum(locked components)`. The `_raw` / `_scrubbed` / `_dust_filtered` pair from earlier supply-cube generations is superseded by the component shape.

When a future flavor lands (e.g., `_compliant`, `_treasury_excluded`), it ships as a column suffix on the existing cube — never a cube-name suffix.

---

## Display labels

Cubes carry display labels (`token_symbol`, `protocol_code`, `protocol_name`, chain readable name, etc.) as side-emit columns alongside grain keys + measures. Display labels are NOT in the grain (not in GROUP BY) — they ride along via the underlying view's denormalization.

This is a pragmatic choice given partial dim-table infrastructure. Drift risk (e.g., a token rebrand contaminating historical rows) is accepted. When dim infrastructure matures (per-classification dim tables for `transfer_type` / chain attributes / etc.), the display-label retention decision gets revisited.

---

## Migration discipline

Cubes are renamed in one swoop with all downstream consumers updated in the same PR series:

- dbt model file renames
- Snowflake alias config updates
- `dim_metric_catalog_seed.csv` row updates (every alias rename + every measure column rename propagates)
- Comparison view `ref()` calls updated
- QH SSOT cube (`agg_comparison_chain_contract_date`) UNION ALL clauses updated
- `_comparison.yml` `accepted_values` whitelist expanded
- Schema.yml entries + mutation-resistance tests aligned to new column names
- `validation_thresholds.yml` keys updated
- `dbt_project.yml` vars + group config updated
- Frontend config sweep (cross-repo touches where applicable)
- Documentation refresh (`metrics_tables_overview.md` + `data_flow/evm_metrics_data_flow.html/json` + `INDEX.md`)

No backward-compat aliases are kept after a rename. Downstream consumers fix-up in the same PR; intermediate states are not preserved.

---

## SSOT integration

The QH Single-Source-of-Truth comparison cube `agg_comparison_chain_contract_date` operates at `(block_date, chain, contract_address, metric)` grain. Cubes that naturally fit this grain UNION their comparison views into it.

Cubes at non-fitting grains (by_entity, chain × transfer_type, protocol-family, etc.) ship STANDALONE comparison views — they do not synthesize their grain into the chain × contract × date shape (encoding a grain into the wrong key column would create downstream consumer coupling that future schema evolution has to unwind).

Per-grain SSOT design — fixed # of SSOT cubes parallel to # of cube grains, or a single SSOT with metric-value pivot shape — is a separate deliberate design scope (tracked in the per-grain SSOT design backlog).

---

## Cross-links

- `metrics_tables_overview.md` — per-cube reference (alias / FQN / grain / columns / consumers)
- `INDEX.md` — top-level docs index
- `flavors/` — QH failure-stack flavor taxonomy
- `pipeline_arms.md` — pipeline-arm decomposition
- `quality_hub_input_inventory.md` — QH consumer surface
- `legacy_methodology/pricing_waterfall.md` — pricing fallback semantics (peg-currency guard convention)
- `legacy_methodology/supply_zeroing.md` — reserve-address exclusion convention
- `legacy_methodology/transfer_tagging.md` — labeled_transfer_type universe
- `nextgen_architecture/supply_methodology_audit.md` — supply cube L0–L10 walk
