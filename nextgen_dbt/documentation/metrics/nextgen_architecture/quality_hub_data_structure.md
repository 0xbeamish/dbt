---
title: Quality Hub data structure — canonical architecture reference
description: Current Quality Hub data model after the 2026-05-26 canonical observation refactor.
audience: data fleet authors, Quality Hub API/frontend consumers, reviewers
last_updated: 2026-05-26
---

# Quality Hub data structure

Quality Hub now stores comparisons in a **canonical long/tidy observation table**. Metrics cubes remain the upstream durable facts and stay wide/strongly typed. Quality Hub is the comparison layer that combines those metrics cubes with legacy and reported sources.

The current path is:

```
metrics cubes + legacy sources + reported sources
  -> quality_hub_preferred_comparison_source_rows()
  -> agg_quality_hub_metric_observations
  -> vw_quality_hub_metric_pairwise_diffs
  -> vw_quality_hub_metric_grid
```

The old `agg_comparison_*`, `vw_comparison_*`, `external_pegs`, `_shared`, and `migration_validation` compatibility assets are intentionally retired. Downstream consumers must adapt to the canonical observation table or to views derived from it; dbt will no longer refresh the old physical tables/views.

## Canonical Assets

| Asset | Materialization | Role |
|---|---:|---|
| `quality_hub_metric_series_seed` | seed | Semantic config: maps adapter labels such as `nextgen_scrubbed` to canonical `metric`, `metric_type`, `source`, `series_label`, `unit`, and `comparison_group`. |
| `dim_quality_hub_metric_series` | table | Queryable semantic config with thresholds from `validation_thresholds.yml`. |
| `agg_dune_stablecoin_supply` | table | Dune reported supply source consumed by the adapter. |
| `agg_quality_hub_metric_observations` | incremental table | Canonical long/tidy Quality Hub storage. |
| `vw_quality_hub_metric_pairwise_diffs` | view | Derived source-pair edge view for diff/status computation. |
| `vw_quality_hub_metric_grid` | view | Derived wide serving projection for screenshot-style grid consumers. |

## Canonical Observation Schema

`agg_quality_hub_metric_observations` is the storage contract. Its grain is one row per:

```
run_date
block_date
grain_type
aggregate_key_hash
metric
metric_type
source
unit
```

Key columns:

| Column group | Columns |
|---|---|
| Snapshot/date | `run_date`, `block_date`, `loaded_at` |
| Aggregate key | `domain`, `grain_type`, `aggregate_key_hash`, `chain`, `contract_address`, `symbol`, `artemis_protocol_id`, `labeled_transfer_type` |
| Metric identity | `metric`, `metric_type`, `source`, `series_label`, `unit` |
| Value | `value` |
| Source metadata | `source_model`, `source_column`, `source_extraction_note`, `legacy_qh_metric`, `legacy_qh_source`, `emitted_from_model` |
| Comparison config | `comparison_group`, `is_diffable`, `warn_relative`, `fail_relative`, `absolute_floor`, `tolerance_relative`, `tolerance_absolute`, `direction`, `parity_status`, `methodology_version` |
| Source diagnostics | `source_status`, `source_abs_diff_vs_legacy`, `source_rel_diff_vs_legacy` |

Current emitted grains are `chain_contract` and `chain`. Future grains must extend the seed and accepted-values tests in the same PR that adds source coverage.

## Metric Semantics

Metrics cubes stay wide:

- Transfer cubes emit paired `_observed` / `_filtered` columns.
- Supply and holders emit `total_*` plus named component columns: `bridged_*`, `treasury_*`, `premint_*`, `peg_stability_*`, and `wrap_mint_*`.
- Circulating supply/holders are derived by `circulating_residual()` in the Quality Hub source adapter, not stored as cube columns.

Quality Hub stores those values long:

| `metric` | `metric_type` examples | `source` examples |
|---|---|---|
| `transfer_volume` | `filtered`, `observed` | `legacy`, `nextgen` |
| `transfer_count` | `filtered`, `observed` | `legacy`, `nextgen` |
| `dau` | `filtered`, `observed` | `legacy`, `nextgen` |
| `supply` | `circulating`, `total`, `reported` | `legacy`, `nextgen`, `coingecko`, `dune` |
| `holders` | `circulating`, `total` | `legacy`, `nextgen` |
| `fees` | `observed` | `legacy`, `nextgen` |
| `tvl` | `reported` | `defillama` |
| `dex_volume` | `reported` | `defillama` |

## Source Adapter

`quality_hub_preferred_comparison_source_rows()` inlines the source logic that used to live in many `vw_comparison_*` models.

Current source coverage:

| Metric family | Grain | Nextgen source | Legacy/reported source |
|---|---|---|---|
| Transfer volume/count/DAU | `chain_contract` | `agg_daily_evm_transfer_metrics_chain_contract` | `LEGACY_PROD.fact_ethereum_stablecoin_metrics_all` |
| Supply/holders | `chain_contract` | `agg_daily_evm_supply_metrics_chain_contract` | `LEGACY_PROD.agg_daily_stablecoin_breakdown_with_labels_silver`, CoinGecko observations, `agg_dune_stablecoin_supply` |
| Fees | `chain` | `agg_daily_evm_fees_metrics_chain_asset_class` | `LEGACY_PROD.fact_ethereum_stablecoin_fees` |
| TVL / DEX volume | `chain` | n/a | `LEGACY_PROD.agg_defillama_chain_fees_rev_tvl_dex_vol_gold` |

The adapter emits legacy QH labels only as a mapping boundary (`legacy_qh_metric`, `legacy_qh_source`). The durable public semantics come from `dim_quality_hub_metric_series`; frontend/API consumers should not key behavior from the bridge columns.

DefiLlama is currently wired as an external-only chain-grain observation source
for Ethereum TVL and DEX volume. It is not used as a stablecoin supply
comparator because the available source is chain-grain DeFi TVL/DEX volume, not
contract-grain stablecoin supply.

## Pairwise And Grid Views

`vw_quality_hub_metric_pairwise_diffs` derives all comparable pairs for observations with the same run date, block date, grain, aggregate key, metric, comparison group, and unit. Same-source pairs are intentional because methodology diffs such as `nextgen_filtered` vs `nextgen_observed` are useful.

`vw_quality_hub_metric_grid` pivots canonical observations into value columns such as:

- `value_legacy_filtered`
- `value_legacy_circulating`
- `value_legacy_observed`
- `value_nextgen_filtered`
- `value_nextgen_observed`
- `value_nextgen_circulating`
- `value_nextgen_total`
- `value_coingecko_reported`
- `value_dune_reported`
- `value_defillama_reported`

This grid is a serving projection, not canonical storage.

## Downstream Contract

Frontend/API consumers should treat `agg_quality_hub_metric_observations` as the source of truth and `vw_quality_hub_metric_grid` as a convenience projection. They should not depend on retired `agg_comparison_*` or `vw_comparison_*` assets.

Line charts should query the long observation table by `run_date`, `block_date`,
aggregate keys, `metric`, `source`, `metric_type`, and `series_label`. This is
what makes sparse external sources, including `series_label=defillama_reported`,
plottable without adding a new wide column for every chart variant. Tables that
need the screenshot-style layout should read `vw_quality_hub_metric_grid`, which
pivots `defillama_reported` into `value_defillama_reported`.

`source_extraction_note` is human traceability metadata. It may contain prose or
a SQL-like expression, but it is not an executable SQL contract.

Adding a metric family means:

1. Add or ratify the upstream metrics cube columns.
2. Add rows to `quality_hub_metric_series_seed`.
3. Extend `quality_hub_preferred_comparison_source_rows()`.
4. Extend tests/docs for any new grain, source, metric, or metric type.
5. Let pairwise/grid views derive from the canonical observations.
