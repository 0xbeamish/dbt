---
title: Quality Hub Input Inventory
description: Per-file inventory of every Quality Hub model in nextgen_dbt and the upstream nextgen + legacy tables each one consumes. Companion to quality_hub_failure_stack_flavors.md.
audience: Engineers diagnosing QH parity gaps, anyone wiring a new chain or metric class into QH.
last_updated: 2026-05-20
---

# Quality Hub Input Inventory

The Quality Hub (QH) compares nextgen metrics against the legacy stablecoin facts and against external pegs (CoinGecko). It lives in `nextgen_dbt/models/quality_hub/` and lands its aggregate outputs in `CORE.QUALITY_HUB.*`. This doc is the **canonical inventory** of which upstream tables each QH model reads.

Companion docs:
- `quality_hub_failure_stack_flavors.md` — categorizes the FAIL patterns observed on these inputs.
- `flavors/scrubbed.md` — defines the `_raw` / `_scrubbed` column flavors that the nextgen metrics cubes emit.
- `pipeline_arms.md` — legacy arm filter inventory + nextgen-flavor mapping.

---

## QH directory layout

```
nextgen_dbt/models/quality_hub/
├── _shared/                          # cross-subtree rollup
│   └── agg_quality_hub_summary.sql
├── comparison/                       # legacy ↔ nextgen comparisons
│   ├── vw_comparison_stablecoin_dau.sql
│   ├── vw_comparison_stablecoin_supply.sql
│   ├── vw_comparison_stablecoin_tokenholder_count.sql
│   ├── vw_comparison_stablecoin_transfer_count.sql
│   ├── vw_comparison_stablecoin_transfer_volume_all.sql
│   ├── agg_comparison_chain_contract_date.sql     # SSOT cube (per contract per day)
│   ├── vw_comparison_chain_contract_date_enriched.sql
│   ├── agg_comparison_chain_date.sql              # chain-grain rollup
│   └── agg_comparison_homepage.sql                # homepage tile rollup
├── external_pegs/                    # nextgen ↔ CoinGecko peg checks
│   ├── vw_external_peg_stablecoin_supply.sql
│   └── agg_external_peg_summary.sql
└── migration_validation/             # token-transfers parity scaffolding
    ├── vw_migration_validation_audit_findings.sql
    ├── vw_migration_validation_coverage_shape.sql
    ├── vw_migration_validation_legacy_vs_raw_agreement.sql
    ├── vw_migration_validation_null_rates.sql
    └── vw_migration_validation_watermarks.sql
```

Materialized aggregates (`agg_*`) land at `CORE.QUALITY_HUB.*`. Comparison views (`vw_*`) are inlined by Snowflake at compile time, so the partition-pruning and predicate-pushdown of the underlying base table flow through them.

---

## Per-file input inventory

### `comparison/` — legacy ↔ nextgen

Each per-shape view stages two arms — `legacy_*` from `LEGACY_PROD.*` and `nextgen_*` from a `METRICS.EVM.*` cube — and aligns them on `(chain, contract_address, date)`. The five per-shape views are the leaf inputs; `agg_comparison_chain_contract_date` UNIONs them by `comparison_shape`.

| Model | Nextgen source | Legacy source | Other |
|---|---|---|---|
| `vw_comparison_stablecoin_transfer_volume_all` | `agg_daily_evm_transfer_metrics_chain_contract_transfer_type` (→ `METRICS.EVM.daily_transfer_metrics_chain_contract_transfer_type`) | `LEGACY_PROD.fact_ethereum_stablecoin_metrics_all` | — |
| `vw_comparison_stablecoin_transfer_count` | `agg_daily_evm_transfer_metrics_chain_contract_transfer_type` | `LEGACY_PROD.fact_ethereum_stablecoin_metrics_all` | — |
| `vw_comparison_stablecoin_supply` | `agg_daily_evm_supply_metrics_chain_contract` (→ `METRICS.EVM.daily_supply_metrics_chain_contract`) | `LEGACY_PROD.agg_daily_stablecoin_breakdown_with_labels_silver` | `vw_coingecko_daily_token_observations_by_chain` (CG anchor arm) |
| `vw_comparison_stablecoin_tokenholder_count` | `agg_daily_evm_supply_metrics_chain_contract` | `LEGACY_PROD.agg_daily_stablecoin_breakdown_with_labels_silver` | — |
| `vw_comparison_stablecoin_dau` | `agg_daily_evm_transfer_metrics_chain_contract_address_transfer_type` (→ `METRICS.EVM.daily_transfer_metrics_chain_contract_address_transfer_type`) | `LEGACY_PROD.fact_ethereum_stablecoin_metrics_all` | — |

Roll-ups:

| Model | Reads | Purpose |
|---|---|---|
| `agg_comparison_chain_contract_date` | the five `vw_comparison_stablecoin_*` views above | Per-(chain, contract, date, shape) status cube. The QH SSOT — every downstream consumer routes through here. |
| `vw_comparison_chain_contract_date_enriched` | `agg_comparison_chain_contract_date` + `gold_protocol_contracts` | Adds dim-enriched contract metadata (protocol, peg-stability mechanism, etc.) for UI/analyst surfacing. |
| `agg_comparison_chain_date` | `agg_comparison_chain_contract_date` + `agg_daily_evm_transfer_metrics_chain_asset_class` (→ `METRICS.EVM.daily_transfer_metrics_chain_asset_class`) + `agg_daily_evm_supply_metrics_chain_asset_class` (→ `METRICS.EVM.daily_supply_metrics_chain_asset_class`) + `LEGACY_PROD.fact_ethereum_stablecoin_metrics_all` + `LEGACY_PROD.agg_daily_stablecoin_breakdown_with_labels_silver` | Chain-grain rollup. Re-anchors the contract-level comparison at the chain grain so QH can flag chain-level drift independent of any single contract. |
| `agg_comparison_homepage` | `agg_comparison_chain_date` | Top-level tile rollup powering the QH homepage. |

### `external_pegs/` — nextgen ↔ CoinGecko

| Model | Nextgen source | External source |
|---|---|---|
| `vw_external_peg_stablecoin_supply` | — (no nextgen ref — wraps CG directly) | `vw_coingecko_daily_token_observations_by_chain` |
| `agg_external_peg_summary` | `vw_external_peg_stablecoin_supply` | (transitively) `vw_coingecko_daily_token_observations_by_chain` |

The external-peg arm doesn't pair nextgen against legacy; it pairs nextgen-bound CoinGecko observations against the same CG snapshot at a higher grain to detect issuer-reported vs CG drift. The actual nextgen-vs-CG comparison flows in via `vw_comparison_stablecoin_supply`, which carries both `nextgen_*` and `coingecko_*` arms.

### `_shared/`

| Model | Reads |
|---|---|
| `agg_quality_hub_summary` | `agg_external_peg_summary` |

This is the cross-subtree summary surfaced to consumers. It reads `agg_external_peg_summary` only — the two models have incompatible schemas (generic signal-grain vs metric-specific strip), so the comparison rollup is not included here. Consumers wanting the comparison rollup go directly to `agg_comparison_homepage`.

### `migration_validation/` — token-transfers parity scaffolding

These views audit the `_raw` ↔ legacy agreement of `fact_evm_token_transfers` itself (the upstream of the metrics cubes), not the metrics output. They are scaffolding for the parity-cube → `_scrubbed` cutover and will retire when token-transfers parity stabilizes.

| Model | Reads |
|---|---|
| `vw_migration_validation_audit_findings` | (no refs — surfaces hand-curated findings) |
| `vw_migration_validation_coverage_shape` | `agg_daily_evm_transfer_metrics_chain_contract_transfer_type` + `gold_protocol_contracts` + `LEGACY_PROD.fact_ethereum_stablecoin_metrics_all` |
| `vw_migration_validation_legacy_vs_raw_agreement` | `agg_comparison_chain_contract_date` |
| `vw_migration_validation_null_rates` | `vw_evm_token_transfers_labeled` |
| `vw_migration_validation_watermarks` | `int_metadata_recency` |

---

## Consolidated input inventory

### Nextgen metrics cubes (in `METRICS.EVM`)

Five cubes carry the QH-comparable signal. All five emit paired `_raw` + `_scrubbed` columns from a single materialized cube (see `flavors/scrubbed.md`).

| Model name (dbt) | Snowflake FQN | Used by | Metric class |
|---|---|---|---|
| `agg_daily_evm_transfer_metrics_chain_contract_transfer_type` | `METRICS.EVM.daily_transfer_metrics_chain_contract_transfer_type` | `vw_comparison_stablecoin_transfer_volume_all`, `vw_comparison_stablecoin_transfer_count`, `vw_migration_validation_coverage_shape` | Transfer volume + count |
| `agg_daily_evm_supply_metrics_chain_contract` | `METRICS.EVM.daily_supply_metrics_chain_contract` | `vw_comparison_stablecoin_supply`, `vw_comparison_stablecoin_tokenholder_count` | Supply + holder count |
| `agg_daily_evm_transfer_metrics_chain_contract_address_transfer_type` | `METRICS.EVM.daily_transfer_metrics_chain_contract_address_transfer_type` | `vw_comparison_stablecoin_dau` | DAU |
| `agg_daily_evm_transfer_metrics_chain_asset_class` | `METRICS.EVM.daily_transfer_metrics_chain_asset_class` | `agg_comparison_chain_date` | Chain-grain transfer + DAU |
| `agg_daily_evm_supply_metrics_chain_asset_class` | `METRICS.EVM.daily_supply_metrics_chain_asset_class` | `agg_comparison_chain_date` | Chain-grain supply |

### Other nextgen refs

| Model | Used by | Purpose |
|---|---|---|
| `vw_coingecko_daily_token_observations_by_chain` | `vw_comparison_stablecoin_supply`, `vw_external_peg_stablecoin_supply` | CoinGecko-by-chain supply observations (external peg anchor). |
| `vw_evm_token_transfers_labeled` | `vw_migration_validation_null_rates` | Diagnostic labeled view for null-rate auditing of the token-transfers extraction. Not used for the live QH comparisons themselves (which go through the metrics cubes). |
| `gold_protocol_contracts` | `vw_comparison_chain_contract_date_enriched`, `vw_migration_validation_coverage_shape` | Contract dim enrichment (protocol, peg-stability mechanism, etc.). |
| `int_metadata_recency` | `vw_migration_validation_watermarks` | Detection-system watermarks for the token-transfers pipeline. |

### Legacy sources (in `LEGACY_PROD`)

| Source | Used by |
|---|---|
| `LEGACY_PROD.fact_ethereum_stablecoin_metrics_all` | `vw_comparison_stablecoin_transfer_volume_all`, `vw_comparison_stablecoin_transfer_count`, `vw_comparison_stablecoin_dau`, `agg_comparison_chain_date`, `vw_migration_validation_coverage_shape` |
| `LEGACY_PROD.agg_daily_stablecoin_breakdown_with_labels_silver` | `vw_comparison_stablecoin_supply`, `vw_comparison_stablecoin_tokenholder_count`, `agg_comparison_chain_date` |

Note: the legacy table name (`fact_ethereum_stablecoin_metrics_all`) is misleading — it carries all chains, not just Ethereum. The `_all` suffix names the **legacy arm** (`_all` vs `_p2p` vs `_artemis`), not the chain scope. This is the legacy `_all`-arm fact and is mirrored by the nextgen `_scrubbed` column flavor.

---

## Lineage shape (visual)

```
LEGACY_PROD.fact_ethereum_stablecoin_metrics_all ─┐
LEGACY_PROD.agg_daily_stablecoin_breakdown_…silver ┤
                                                  │
METRICS.EVM.daily_transfer_metrics_chain_contract_transfer_type ─────────┼──▶ 5x vw_comparison_stablecoin_* ──▶ agg_comparison_chain_contract_date
METRICS.EVM.daily_supply_metrics_chain_contract ───────────────────┤                                                │
METRICS.EVM.daily_transfer_metrics_chain_contract_address_transfer_type ──────────┤                                                ├─▶ vw_comparison_chain_contract_date_enriched
                                                  │                                                │
vw_coingecko_daily_token_observations_by_chain ───┘                                                │
                                                                                                   ├─▶ agg_comparison_chain_date ──▶ agg_comparison_homepage
METRICS.EVM.daily_transfer_metrics_chain_asset_class ─────────────────────────────────────────────────────────────┤
METRICS.EVM.daily_supply_metrics_chain_asset_class ──────────────────────────────────────────────────────────────┘

vw_coingecko_daily_token_observations_by_chain ──▶ vw_external_peg_stablecoin_supply ──▶ agg_external_peg_summary ──▶ agg_quality_hub_summary
```

Migration-validation lane (parallel, scaffolding only):

```
METRICS.EVM.daily_transfer_metrics_chain_contract_transfer_type ──▶ vw_migration_validation_coverage_shape
agg_comparison_chain_contract_date ────────▶ vw_migration_validation_legacy_vs_raw_agreement
vw_evm_token_transfers_labeled ────────────▶ vw_migration_validation_null_rates
int_metadata_recency ──────────────────────▶ vw_migration_validation_watermarks
```

---

## Adding a new metric class to QH

Wiring a new metric class (e.g., fees) into QH requires three things:

1. **A nextgen cube** in `METRICS.EVM.*` carrying the new metric with paired `_raw` + `_scrubbed` columns. Today the candidates are `agg_daily_evm_fees_metrics_chain_asset_class`, `agg_daily_evm_transfer_metrics_chain_asset_class_transfer_type`, `agg_daily_evm_transfer_metrics_chain_contract`, `agg_daily_evm_transfer_metrics_symbol*`, `agg_daily_evm_transfer_metrics_chain_protocol_transfer_type` — none are currently wired into QH.
2. **A per-shape comparison view** `vw_comparison_<shape>.sql` that stages `legacy_<metric>` and `nextgen_<metric>_raw` / `_scrubbed`, aligned on `(chain, contract_address, date)`.
3. **Inclusion in `agg_comparison_chain_contract_date.sql`** via an additional `UNION ALL` clause tagged with the new `comparison_shape`.

`agg_comparison_chain_date` + `agg_comparison_homepage` pick it up automatically once it's in the SSOT cube.

---

## Open items as of 2026-05-20

- **SVM / MoveVM / NEARVM / TVM / XRPL not wired.** QH only covers EVM today. `agg_daily_svm_token_transfer_metrics` exists but has no comparison view + no `agg_comparison_*` row.
- **Migration-validation views are scaffolding** and should retire when token-transfers parity stabilizes (tracked in `flavors/migration_from_legacy.md`).
- **`agg_quality_hub_summary` only carries external-pegs today** — does not roll up `agg_comparison_homepage`. Intentional: the two models have incompatible schemas. `agg_quality_hub_summary` uses a generic signal-grain shape `(signal_key, grain_keys, value, threshold_warn, threshold_fail, status)`; `agg_comparison_homepage` uses a metric-specific shape `(metric, chain, latest_status, rel_diff_*, days_in_breach_30d, trend)`. The comparison rollup is served directly from `agg_comparison_homepage` to comparison-UI consumers. Extending `agg_quality_hub_summary` to include the comparison lane would require a normalization layer mapping the metric-specific shape to the generic signal shape — a separate design decision outside the scope of this inventory.

## Additions as of 2026-05-23

- **`fees` metric class — standalone view added (issue #4958).** `vw_comparison_stablecoin_fees.sql` compares `legacy: fact_ethereum_stablecoin_fees.stablecoin_fees` vs `nextgen: agg_daily_evm_fees_metrics_chain_asset_class.fees_usd` at chain-date grain, Ethereum only, 90-day trailing. The view is **standalone** (Option C per Phase 4 precedent) — NOT pivoted into `agg_comparison_chain_contract_date` SSOT because fees have no `contract_address` (gas fees are transaction-level, not token-contract-level). Threshold entry `comparison.metrics.stablecoin_fees` added to `contracts/validation_thresholds.yml` + `dbt_project.yml` mirror (warn=0.001, fail=0.005, absolute_floor=$100K, pending_phase_2). No `_scrubbed` variant — gas fees have no mint/burn carve-out concept.
