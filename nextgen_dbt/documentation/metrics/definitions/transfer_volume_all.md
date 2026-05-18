> **📍 Pipeline arm:** `_all` arm. See [`../pipeline_arms.md`](../pipeline_arms.md) for the 3-arm framework. **Nextgen equivalent:** `_scrubbed` column on the single production cube `agg_daily_token_transfer_metrics` (paired with `_raw`), per the ratified single-cube architecture (Chris's ratify + ratify). The standalone parity cube `parity_agg_daily_evm_token_transfer_metrics` is the current materialization but is being retired post-soak in favor of the `_scrubbed` column. See [`../flavors/scrubbed.md`](../flavors/scrubbed.md) for the canonical `_scrubbed` definition.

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

## Nextgen — `_scrubbed` column (ratified design)

per ratified design, the nextgen `_scrubbed` column on `agg_daily_token_transfer_metrics` mirrors the legacy `_all` arm filter set EXACTLY — nothing more, nothing less:
1. `coalesce(amount_usd, amount_native) IS NOT NULL AND > 0` (NULL/zero filter)
2. COALESCE-to-1 for missing prices via `coalesce(amount_usd, amount_native)`

Materialized as a paired CASE-WHEN column alongside `_raw` in the single production cube (single-cube architecture per ratified design). See [`../flavors/scrubbed.md`](../flavors/scrubbed.md) for the full filter set + open audit items.

**Current state (pre-Phase-2 cutover):** the `_scrubbed` semantic is materialized via the standalone parity cube [`nextgen_dbt/models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics.sql`](../../models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics.sql). Post-cutover, this gets folded into the production cube as the `transfer_volume_scrubbed_*` paired columns + the standalone parity cube retires.

## Nextgen — `_raw` column (new design, no legacy counterpart)

per ratified design, the nextgen `_raw` column on `agg_daily_token_transfer_metrics` applies NO filters (just the universe filter `token_asset_class = 'stablecoin'` for v1 scope):

```sql
-- nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_transfer_metrics.sql:150-152 (current production cube; will be paired with _scrubbed post-cutover)
sum(amount_usd) as transfer_volume_usd,
sum(amount_native)::float as transfer_volume_native,
count(*) as transfer_count,
```

`_raw` has NO legacy counterpart — no legacy pipeline arm applied zero filters. It's the honest-flow metric for consumers who want to see all transfer activity. See [`../flavors/raw.md`](../flavors/raw.md) for the full definition.

Empirically (USDe ETH 2026-05-16): `_raw` = $579M vs legacy `_all` = $410M (+41% gap, driven by `contract_to_contract` flows from Ethena mint/redeem mechanics that legacy `_all` drops).

## Chain-grain `_scrubbed` — mint/burn exclusion (PR #4594)

The chain-grain `_scrubbed` transfer-volume aggregations on `agg_daily_evm_token_metrics_chain` (and the chain-grain comparison view `agg_comparison_chain_date`) additionally exclude rows where `transfer_category IN ('mint', 'burn')`. This mirrors legacy `_all` arm's effective exclusion via a two-step upstream zeroing chain:

1. `macros/stablecoins/agg_chain_stablecoin_transfers.sql:423-425` zeros `transfer_volume` for mint/burn rows.
2. `macros/stablecoins/stablecoin_metrics_all.sql:16` filters `WHERE transfer_volume > 0` — drops those rows.

The shared `legacy_all_filter.sql` macro mirrors only the surface `> 0` filter (NOT the upstream zeroing), so absent the additional category filter, `_scrubbed` chain-grain transfer-volume would include mint/burn rows that legacy drops. Empirical magnitude: typically small at the SUM level but enough to push tight-tolerance parity tests out of band on contracts with material mint/burn activity (e.g., USDY).

**Filter location**: the mint/burn exclusion lives INSIDE the consuming `_scrubbed` aggregation's CASE-WHEN (or in the comparison view CTE pre-wide-cube-cutover, per PR #4594), NOT in the shared `legacy_all_filter.sql` macro. The macro is consumed by parity cubes that emit `mint_volume_usd` / `burn_volume_usd` per-bucket columns and need mint/burn rows present; filtering at the macro layer would zero those columns. This mirrors the existing `vw_comparison_stablecoin_transfer_volume_all` pattern (which applies `labeled_transfer_type NOT IN ('mint','burn')` at the view layer for the analogous reason).

Cross-reference: [`../flavors/scrubbed.md`](../flavors/scrubbed.md) "Mint/burn exclusion for DAU + chain-grain transfer" subsection — canonical filter-set definition.

## Drift expectation

- **`_scrubbed` vs legacy `_all`**: empirically ~0.05% diff on USDe ETH 2026-05-16. Within parity-warn band per `_validation_thresholds.yml`. Open audit item: reconcile parity cube SQL vs `legacy_all_filter.sql` macro filter scope (parity cube may apply MORE inline filters than the thin macro — needs Peter audit pre-cutover).
- **`_raw` vs legacy `_all`**: structural +41% on c2c-heavy contracts (USDe), +2-3% on p2p-dominant (USDT). Intentional methodology delta — `_raw` is the honest flow.

## Status

**Phase 1 covered** — parity cube cent-perfect against legacy on ratified chains/contracts. Single-cube refactor (paired `_raw` + `_scrubbed` columns) is Phase 2 work per [`../flavors/migration_from_legacy.md`](../flavors/migration_from_legacy.md).

## Cross-refs

- Pipeline arms framework: [`../pipeline_arms.md`](../pipeline_arms.md)
- Canonical `_scrubbed` definition: [`../flavors/scrubbed.md`](../flavors/scrubbed.md)
- Canonical `_raw` definition: [`../flavors/raw.md`](../flavors/raw.md)
- Migration sequencing: [`../flavors/migration_from_legacy.md`](../flavors/migration_from_legacy.md)
- Decisions log: [`../flavors/decisions_log.md`](../flavors/decisions_log.md)
- Parity cube (current): `nextgen_dbt/models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics.sql`
- Filter macro: `nextgen_dbt/macros/comparison/legacy_all_filter.sql`
- Comparison view: `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_transfer_volume_all.sql`
- Chain-grain rollup: `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_metrics_chain.sql`
- Rollout sequencing: [`../rollout_playbook.md`](../rollout_playbook.md) §F (Fork F)
