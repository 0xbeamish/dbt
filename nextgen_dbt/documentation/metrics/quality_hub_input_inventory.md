---
title: Quality Hub Input Inventory
description: Current upstream inputs and model inventory for the canonical Quality Hub comparison layer.
audience: Engineers diagnosing QH parity gaps, reviewers, API/frontend consumers.
last_updated: 2026-05-26
---

# Quality Hub Input Inventory

Quality Hub compares nextgen metrics against legacy and reported sources, then stores the result in the canonical long observation table:

`CORE.QUALITY_HUB.agg_quality_hub_metric_observations`

The prior `agg_comparison_*`, `vw_comparison_*`, `external_pegs`, `_shared`, and `migration_validation` dbt assets have been retired. Their source-selection logic now lives in `quality_hub_preferred_comparison_source_rows()`. dbt will not keep the retired assets fresh; consumers must read the canonical observation table or derived views below.

## Directory Layout

```
nextgen_dbt/models/quality_hub/
├── canonical_observations.yml
├── dim_quality_hub_metric_series.sql
├── comparison/
│   ├── agg_quality_hub_metric_observations.sql
│   ├── vw_quality_hub_metric_pairwise_diffs.sql
│   └── vw_quality_hub_metric_grid.sql
├── cross_source_checks/
│   ├── _cross_source_checks.yml
│   ├── _dune_sources.yml
│   └── agg_dune_stablecoin_supply.sql
└── seeds/
    └── quality_hub_metric_series_seed.csv
```

## Canonical Models

| Model | Reads | Purpose |
|---|---|---|
| `dim_quality_hub_metric_series` | `quality_hub_metric_series_seed`, `validation_thresholds` var mirror | Semantic mapping and threshold config. |
| `agg_dune_stablecoin_supply` | Dune token transfer/log sources | Independent reported supply source for Dune. |
| `agg_quality_hub_metric_observations` | `quality_hub_preferred_comparison_source_rows()`, `dim_quality_hub_metric_series` | Canonical long/tidy observations. |
| `vw_quality_hub_metric_pairwise_diffs` | `agg_quality_hub_metric_observations` | Pairwise diff/status edges. |
| `vw_quality_hub_metric_grid` | `agg_quality_hub_metric_observations`, `vw_quality_hub_metric_pairwise_diffs` | Wide serving view for grid consumers. |

## Source Adapter Inputs

The adapter emits current coverage for `chain_contract` and `chain` grains.

| Metric family | Grain | Nextgen source | Legacy source | Reported source |
|---|---|---|---|---|
| Transfer volume | `chain_contract` | `agg_daily_evm_transfer_metrics_chain_contract.transfer_volume_usd_{filtered,observed}` | `LEGACY_PROD.fact_ethereum_stablecoin_metrics_all.stablecoin_transfer_volume` | — |
| Transfer count | `chain_contract` | `agg_daily_evm_transfer_metrics_chain_contract.transfer_count_{filtered,observed}` | `LEGACY_PROD.fact_ethereum_stablecoin_metrics_all.stablecoin_daily_txns` | — |
| DAU | `chain_contract` | `agg_daily_evm_transfer_metrics_chain_contract.unique_senders_{filtered,observed}` | `LEGACY_PROD.fact_ethereum_stablecoin_metrics_all.from_address` | — |
| Supply | `chain_contract` | `agg_daily_evm_supply_metrics_chain_contract.total_supply_usd`; circulating via `circulating_residual('supply_usd')` | `LEGACY_PROD.agg_daily_stablecoin_breakdown_with_labels_silver.stablecoin_supply` | CoinGecko reported supply, `agg_dune_stablecoin_supply.peg_supply_usd` |
| Holders | `chain_contract` | `agg_daily_evm_supply_metrics_chain_contract.total_holders`; circulating via `circulating_residual('holders')` | `LEGACY_PROD.agg_daily_stablecoin_breakdown_with_labels_silver.address` where `stablecoin_supply > 0` | — |
| Fees | `chain` | `agg_daily_evm_fees_metrics_chain_asset_class.fees_usd` | `LEGACY_PROD.fact_ethereum_stablecoin_fees.stablecoin_fees` | — |
| TVL | `chain` | — | — | `LEGACY_PROD.agg_defillama_chain_fees_rev_tvl_dex_vol_gold.tvl` |
| DEX volume | `chain` | — | — | `LEGACY_PROD.agg_defillama_chain_fees_rev_tvl_dex_vol_gold.dex_volumes` |

## Metrics Cube Inputs

| dbt model | Snowflake FQN | QH usage |
|---|---|---|
| `agg_daily_evm_transfer_metrics_chain_contract` | `METRICS.EVM.daily_transfer_metrics_chain_contract` | Transfer volume/count/DAU at `(date, chain, contract)` using `_filtered` and `_observed` flavor columns. |
| `agg_daily_evm_supply_metrics_chain_contract` | `METRICS.EVM.daily_supply_metrics_chain_contract` | Supply and holders at `(date, chain, contract)` using `total_*` plus named components. |
| `agg_daily_evm_fees_metrics_chain_asset_class` | `METRICS.EVM.daily_fees_metrics_chain_asset_class` | Stablecoin fees at `(date, chain)`. |

## Legacy And Reported Inputs

| Source | QH usage |
|---|---|
| `LEGACY_PROD.fact_ethereum_stablecoin_metrics_all` | Legacy transfer volume, transfer count, and DAU. |
| `LEGACY_PROD.agg_daily_stablecoin_breakdown_with_labels_silver` | Legacy circulating-style supply and holders. |
| `vw_coingecko_daily_token_observations_by_chain` | CoinGecko reported supply valuation. |
| `agg_dune_stablecoin_supply` | Dune reported supply valuation. |
| `LEGACY_PROD.agg_defillama_chain_fees_rev_tvl_dex_vol_gold` | DefiLlama reported chain TVL and DEX volume. |

## Lineage Shape

```
METRICS.EVM.daily_transfer_metrics_chain_contract ───────────────┐
METRICS.EVM.daily_supply_metrics_chain_contract ─────────────────┤
METRICS.EVM.daily_fees_metrics_chain_asset_class ────────────────┤
LEGACY_PROD.fact_ethereum_stablecoin_metrics_all ────────────────┤
LEGACY_PROD.agg_daily_stablecoin_breakdown_with_labels_silver ───┤
vw_coingecko_daily_token_observations_by_chain ──────────────────┤
agg_dune_stablecoin_supply ──────────────────────────────────────┤
LEGACY_PROD.agg_defillama_chain_fees_rev_tvl_dex_vol_gold ───────┘
        │
        ▼
quality_hub_preferred_comparison_source_rows()
        │
        ▼
agg_quality_hub_metric_observations
        ├──▶ vw_quality_hub_metric_pairwise_diffs
        └──▶ vw_quality_hub_metric_grid
```

## Adding Coverage

Adding a new metric, source, or grain requires:

1. The upstream metrics cube column or reported-source table.
2. A `quality_hub_metric_series_seed` row for every emitted series.
3. Source SQL in `quality_hub_preferred_comparison_source_rows()`.
4. Accepted-values/test updates for any new `metric`, `metric_type`, `source`, `unit`, or `grain_type`.
5. Frontend/API migration to consume the canonical observation shape or a derived serving view.

Line chart consumers should read `agg_quality_hub_metric_observations` directly
and filter by `series_label`; this makes sparse reported sources such as
`defillama_reported` plot without a dedicated chart table. Table/grid consumers
should read `vw_quality_hub_metric_grid`, where `defillama_reported` is exposed
as `value_defillama_reported`.
