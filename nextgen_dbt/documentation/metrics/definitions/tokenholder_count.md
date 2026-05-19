> **📍 Pipeline arm:** holder count is a sibling of `stablecoin_supply` (same `_all` arm cousin pipeline). See [`../pipeline_arms.md`](../pipeline_arms.md) for the 3-arm framework. **PR #4736 update:** the `p2p_holder_count` column has been DROPPED from `agg_daily_evm_token_supply` + `agg_daily_evm_token_supply_chain` cubes (it was a `_p2p` arm mirror; sunset with `_p2p` retirement per ratified design). See [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) §"eoa_addresses assessment" for the canonical EOA-join verdict.

---

# `stablecoin_tokenholder_count`

Count of distinct holder addresses with `stablecoin_supply > 0` per (date, chain, contract). Both legacy and nextgen compute this against the *same* supply universe used for `stablecoin_supply` — it's a sibling metric, not an independent rollup.

## Legacy

Source: same `agg_daily_stablecoin_breakdown_with_labels_silver` used for supply — the holder count is `COUNT(DISTINCT address) WHERE stablecoin_supply > 0` taken over the same per-(date, contract, address) breakdown. The breakdown's row-level zeroing in [`macros/stablecoins/stablecoin_metrics_automatic_labels.sql:12-39`](../../../macros/stablecoins/stablecoin_metrics_automatic_labels.sql) means premint/bridge dim members have `stablecoin_supply = 0` and are therefore *excluded* from the holder count by the `> 0` filter.

The downstream rollup that surfaces a chain-grain holder count is the parity-index legacy query for `stablecoin_tokenholder_count` — verbatim:

```sql
-- metrics_parity_index legacy query pattern (also in vw_comparison_stablecoin_tokenholder_count.sql)
count(distinct case when stablecoin_supply > 0 then address end)::float as value
from {{ source('LEGACY_PROD', 'agg_daily_stablecoin_breakdown_with_labels_silver') }}
where chain = 'ethereum'
 and lower(contract_address) in (select contract_address from stablecoin_universe)
```

The `case when stablecoin_supply > 0` predicate is load-bearing — it propagates the supply zeroing into the holder count, so premint addresses don't show up as "holders" even though they appear in the breakdown rows.

## Nextgen (post PR #4736)

Production: column [`holder_count` on `agg_daily_evm_token_supply.sql`](../../models/metrics/evm/cubes/agg_daily_evm_token_supply.sql) — `COUNT(DISTINCT address)` taken at the cube's contract-day grain over the forward-filled snapshot:

```sql
-- nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_supply.sql (post PR #4736 — p2p_holder_count column dropped)
-- Distinct-count discipline: holder counts are recomputed fresh at this grain
-- against the per-address forward-filled source. balance_native > 0 is already
-- filtered above, so `count(distinct address)` suffices.
count(distinct address) as holder_count
```

The `balance_native > 0` filter is applied earlier in the `stablecoin_balances` CTE, so by the time the COUNT(DISTINCT) runs every row already meets the positive-balance requirement.

**PR #4736 update:** the `p2p_holder_count` column (which was `COUNT(DISTINCT address) WHERE is_wallet`) has been DROPPED. The `is_wallet` flag came from the `eoa_addresses` LEFT JOIN, which was a `_p2p` arm mirror. With `_p2p` sunset, both the column and the join retire. Canonical verdict: [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) §"eoa_addresses assessment".

Chain-grain holder count: column `holder_count` on [`agg_daily_evm_token_supply_chain.sql`](../../models/metrics/evm/cubes/agg_daily_evm_token_supply_chain.sql) — `COUNT(DISTINCT address)` at chain-grain. This is the non-additive computation that motivated the chain-grain cube's existence (SUM-of-contract-grain rollup would double-count cross-token wallets). Similarly `p2p_holder_count` chain-grain column dropped per PR #4736.

Parity sibling: [`parity_agg_daily_evm_token_supply.parity_holder_count`](../../models/metrics/evm/parity/parity_agg_daily_evm_token_supply.sql). Applies Fork F via `COUNT(DISTINCT CASE WHEN is_circulating_for_this_token THEN address END)` — reserve addresses contribute NULL which COUNT(DISTINCT) ignores, mirroring legacy's `WHERE stablecoin_supply > 0` propagation of the zeroing. Per the ratified single-cube architecture, this parity column folds into the production cube as the `holder_count_scrubbed` paired column post-Phase-2 cutover.

## `_scrubbed` = Fork C5 umbrella + canonical parity test post-cutover

The `_scrubbed` flavor for tokenholder count is the Fork F mechanism applied via the Fork C5 umbrella — identical to the supply-class `_scrubbed` filter set (see [`supply.md`](supply.md) "Legacy chain-asymmetric vs nextgen symmetric" framing). The umbrella `('treasury', 'bridge', 'peg_stability_mechanism', 'premint')` is the closed set; `_scrubbed` zeros these contract types in the COUNT DISTINCT via the `is_circulating_for_this_token` flag.

Post-Phase-2 cutover, **`holder_count_scrubbed` becomes the canonical column for QH `legacy ↔ nextgen_scrubbed` parity comparison** for tokenholder_count. The bare `holder_count` column (= `nextgen_all`) is the no-methodology variant. Three QH arms:

| Arm | Source | Aggregation |
|---|---|---|
| `legacy` | `agg_daily_stablecoin_breakdown_with_labels_silver` | `COUNT(DISTINCT address WHERE stablecoin_supply > 0)` — with chain-asymmetric premint(/bridge) zeroing baked in |
| `nextgen_scrubbed` | `agg_daily_evm_token_supply_chain.holder_count_scrubbed` | `COUNT(DISTINCT CASE WHEN is_circulating_for_this_token THEN address END)` — Fork C5 umbrella symmetric |
| `nextgen_all` | `agg_daily_evm_token_supply_chain.holder_count` | `COUNT(DISTINCT address)` over positive-balance addresses — no Fork F |

The current parity_index entry for `stablecoin_tokenholder_count` reads `GOLD.EVM.VW_ADDRESS_BALANCES_LABELED` directly (labeled-view direct read). Per the architectural principle "QH consumes ONLY from `METRICS.<VM>.<table>` surfaces," this entry MUST migrate to read from `METRICS.EVM.DAILY_TOKEN_SUPPLY_CHAIN.holder_count_scrubbed` post-cutover. Documented in `metrics_parity_index.yml` as a cutover task.

**Tolerance band per-chain calibration**: the published tolerance (`0.001 relative / 100 absolute / bidirectional`) is ETH-calibrated. On chains where legacy applies no zeroing but nextgen `_scrubbed` zeroes the full Fork C5 umbrella (Avalanche, Sei, Plume, etc.), structural delta may exceed the band. Recommendation: downgrade these chains to `parity_drift_known` with documented expected-delta notes, mirroring the supply-class `Drift expectation` pattern in [`supply.md`](supply.md).

## Drift expectation

- **Production vs legacy (lg ↔ nx)**: production includes Fork C5 umbrella addresses (treasury/bridge/peg_stability_mechanism/premint); legacy excludes them via the `stablecoin_supply > 0` filter cascading the row-level zeroing. So production holder count > legacy holder count by ~(# of reserve-style addresses with positive balance for that contract). Typically a small fixed offset per stablecoin contract.
- **Parity vs legacy (lg ↔ parity)**: cent-perfect — both apply the umbrella zeroing/exclusion. Empirically aligned on USDT/USDC ethereum.

## Status

**Phase 1 covered**. The holder count is a column on the supply cube rather than a dedicated cube — adequate for current cardinality (parity-index, comparison views, ad-hoc queries). A dedicated `agg_daily_evm_token_holder_count` cube is on the table if access patterns shift; tracked in [`../gaps/dedicated_tokenholder_count_cube.md`](../gaps/dedicated_tokenholder_count_cube.md).

## Cross-refs

- Pipeline arms framework: [`../pipeline_arms.md`](../pipeline_arms.md)
- EOA partial drop verdict: [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) §"eoa_addresses assessment" (canonical, PR #4736)
- Production column: `agg_daily_evm_token_supply.holder_count` (`p2p_holder_count` dropped per PR #4736)
- Chain-grain column: `agg_daily_evm_token_supply_chain.holder_count`
- Parity column: `parity_agg_daily_evm_token_supply.parity_holder_count`
- Comparison view: `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_tokenholder_count.sql`
- Gap entry: [`../gaps/dedicated_tokenholder_count_cube.md`](../gaps/dedicated_tokenholder_count_cube.md)
- Supply definition (sibling): [`supply.md`](supply.md)
- Rollout sequencing: [`../rollout_playbook.md`](../rollout_playbook.md) §F
