> **📍 Pipeline arm:** `_all` arm. See [`../pipeline_arms.md`](../pipeline_arms.md) for the 3-arm framework. **Nextgen equivalent:** `_filtered` column on the single production cube `agg_daily_evm_token_transfer_metrics` (paired with `_observed`), per the ratified single-cube architecture. The wide-cube refactor has landed and the standalone parity cube source files have been retired. See [`../flavors/filtered.md`](../flavors/filtered.md) for the canonical `_filtered` definition.

---

# `stablecoin_transfer_volume_all`

Gross stablecoin transfer volume per (date, chain, contract, from_address), summed over every transfer event the chain emits with `transfer_volume > 0`. The `_all` arm — no self-transfer exclusion, no intra-CEX/MM filter, no MEV filter at the metric-macro layer (upstream `fact_<chain>_stablecoin_transfers` may apply premint/bridge address exclusion).

## Legacy `_all` arm

Source: [`macros/stablecoins/stablecoin_metrics_all.sql:1-80`](../../../macros/stablecoins/stablecoin_metrics_all.sql) — per-chain macro invoked by `fact_<chain>_stablecoin_metrics_all`.

The macro reads `fact_<chain>_stablecoin_transfers`, applies a single filter (`transfer_volume > 0`), then `SUM(transfer_volume)` grouped to per-(date, from_address, contract) grain. The full Phase 1+2 filter chain is two lines:

```sql
-- macros/stablecoins/stablecoin_metrics_all.sql:15-16
from {{ ref("fact_" ~ chain ~ "_stablecoin_transfers") }}
where transfer_volume > 0
```

Pricing is applied downstream via the `waterfall_stablecoin_prices` macro at line 50 — when the price feed has no entry the waterfall falls back to `else 1`, meaning "1 native unit = $1" for stablecoin contracts. Mirroring that fallback verbatim is what `nextgen_dbt/macros/comparison/legacy_all_filter.sql` does on the nextgen side (via `coalesce(amount_usd, amount_native) as amount_usd_legacy`).

## Nextgen — `_filtered` column (ratified design)

per ratified design, the nextgen `_filtered` column on `agg_daily_token_transfer_metrics` mirrors the legacy `_all` arm filter set EXACTLY — nothing more, nothing less:
1. `coalesce(amount_usd, amount_native) IS NOT NULL AND > 0` (NULL/zero filter)
2. COALESCE-to-1 for missing prices via `coalesce(amount_usd, amount_native)`

Materialized as a paired CASE-WHEN column alongside `_observed` in the single production cube (single-cube architecture per ratified design). See [`../flavors/filtered.md`](../flavors/filtered.md) for the full filter set + open audit items.

**Current state:** the `_filtered` semantic is shipped as the `transfer_volume_usd_filtered`, `transfer_volume_native_filtered`, and `transfer_count_filtered` columns on [`nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_transfer_metrics.sql`](../../models/metrics/evm/cubes/agg_daily_evm_token_transfer_metrics.sql). The standalone parity cube source files have been retired.

## Nextgen — `_observed` column (new design, no legacy counterpart)

per ratified design, the nextgen `_observed` column on `agg_daily_evm_token_transfer_metrics` applies NO filters (just the universe filter `token_asset_class = 'stablecoin'` for v1 scope):

```sql
-- nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_transfer_metrics.sql (paired columns)
sum(amount_usd) as transfer_volume_usd_observed,
sum(amount_native)::float as transfer_volume_native_observed,
count(*) as transfer_count_observed,
-- ...paired _filtered columns via legacy_all_filter() macro:
sum(amount_usd_legacy) as transfer_volume_usd_filtered,
sum(amount_native_legacy)::float as transfer_volume_native_filtered,
count(case when amount_usd_legacy > 0 then 1 end) as transfer_count_filtered,
```

`_observed` has NO legacy counterpart — no legacy pipeline arm applied zero filters. It's the honest-flow metric for consumers who want to see all transfer activity. See [`../flavors/observed.md`](../flavors/observed.md) for the full definition.

Empirically (USDe ETH 2026-05-16): `_observed` = $579M vs legacy `_all` = $410M (+41% gap, driven by `contract_to_contract` flows from Ethena mint/redeem mechanics that legacy `_all` drops).

## Chain-grain `_filtered` — mint/burn exclusion (PR #4594)

The chain-grain `_filtered` transfer-volume aggregations on `agg_daily_evm_token_metrics_chain` (and the chain-grain comparison view `agg_comparison_chain_date`) additionally exclude rows where `transfer_category IN ('mint', 'burn')`. This mirrors legacy `_all` arm's effective exclusion via a two-step upstream zeroing chain:

1. `macros/stablecoins/agg_chain_stablecoin_transfers.sql:423-425` zeros `transfer_volume` for mint/burn rows.
2. `macros/stablecoins/stablecoin_metrics_all.sql:16` filters `WHERE transfer_volume > 0` — drops those rows.

The shared `legacy_all_filter.sql` macro mirrors only the surface `> 0` filter (NOT the upstream zeroing), so absent the additional category filter, `_filtered` chain-grain transfer-volume would include mint/burn rows that legacy drops. Empirical magnitude: typically small at the SUM level but enough to push tight-tolerance parity tests out of band on contracts with material mint/burn activity (e.g., USDY).

**Filter location**: the mint/burn exclusion lives INSIDE the consuming `_filtered` aggregation's CASE-WHEN (or in the comparison view CTE pre-wide-cube-cutover, per PR #4594), NOT in the shared `legacy_all_filter.sql` macro. The macro is consumed by parity cubes that emit `mint_volume_usd` / `burn_volume_usd` per-bucket columns and need mint/burn rows present; filtering at the macro layer would zero those columns. This mirrors the existing `vw_comparison_stablecoin_transfer_volume_all` pattern (which applies `labeled_transfer_type NOT IN ('mint','burn')` at the view layer for the analogous reason).

Cross-reference: [`../flavors/filtered.md`](../flavors/filtered.md) "Mint/burn exclusion for DAU + chain-grain transfer" subsection — canonical filter-set definition.

## Drift expectation

- **`_filtered` vs legacy `_all`**: empirically ~0.05% diff on USDe ETH 2026-05-16. Within parity-warn band per `validation_thresholds.yml`. The parity-cube-vs-macro reconciliation concern is resolved by parity cube retirement — `_filtered` consumes `legacy_all_filter()` directly inside the production cube's paired aggregation, with self-transfer / intra-CEX semantics lifted to the upstream labeled-view `is_*_circulating` flags (Phase 3 Option B).
- **`_observed` vs legacy `_all`**: structural +41% on c2c-heavy contracts (USDe), +2-3% on p2p-dominant (USDT). Intentional methodology delta — `_observed` is the honest flow.

## Status

**Wide-cube refactor LANDED** — paired `_observed` + `_filtered` columns ship on `agg_daily_evm_token_transfer_metrics` and its rollup/breakdown siblings. Parity cube source files retired. See [`../flavors/migration_from_legacy.md`](../flavors/migration_from_legacy.md) for the full status of each phase.

## Cross-refs

- Pipeline arms framework: [`../pipeline_arms.md`](../pipeline_arms.md)
- Canonical `_filtered` definition: [`../flavors/filtered.md`](../flavors/filtered.md)
- Canonical `_observed` definition: [`../flavors/observed.md`](../flavors/observed.md)
- Migration sequencing: [`../flavors/migration_from_legacy.md`](../flavors/migration_from_legacy.md)
- Decisions log: [`../flavors/decisions_log.md`](../flavors/decisions_log.md)
- Production cube: `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_transfer_metrics.sql`
- Filter macro: `nextgen_dbt/macros/comparison/legacy_all_filter.sql`
- Comparison view: `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_transfer_volume_all.sql`
- Chain-grain rollup: `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_metrics_chain.sql`
- Rollout sequencing: [`../rollout_playbook.md`](../rollout_playbook.md) §F (Fork F)
