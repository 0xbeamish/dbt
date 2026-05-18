# Historical Chain-Grain `_p2p` / `_artemis` Rollup Investigation — Superseded

**Status:** superseded reference. The current ratified route is `_raw` + `_scrubbed`; `_p2p` and `_artemis` are not active nextgen metric build targets. Do not use this page as an implementation plan.

The chain-grain non-additivity problem (where `COUNT(DISTINCT)` does not compose under `SUM`) was resolved for the supported "all" / future `_scrubbed` semantic by introducing chain-grain cubes — `agg_daily_evm_token_metrics_chain` for transfers and `agg_daily_evm_token_supply_chain` for supply/holder counts.

This page preserves the historical reasoning for why `_p2p` and `_artemis` would have needed their own chain-grain cubes if those flavors had remained active. Under the current flavor plan, those cubes should **not** be built unless a future ratify explicitly reverses the sunset.

## Historical Reasoning

The chain-grain cubes only exist because non-additivity forced them. For the "all" branch:

- Sum-additive metrics (`transfer_volume_usd`, `transfer_count`, `supply_usd`) can be rolled up from contract-grain to chain-grain via plain `SUM` over the contract-grain cube — no separate cube needed.
- Non-additive metrics (`unique_senders` / DAU, `holder_count`) cannot be rolled up via `SUM` because cross-token wallets would double-count. They need a freshly-computed `COUNT(DISTINCT)` at the chain×date grain.

For the "all" branch, the chain-grain cubes (`agg_daily_evm_token_metrics_chain`, `agg_daily_evm_token_supply_chain`) shipped because the comparison-view audit flagged the in-view re-derivation pattern as a quality_hub violation. They now serve as the canonical chain-grain DAU + holder_count surfaces.

The p2p and artemis branches do not have contract-grain production cubes — see [`nextgen_p2p_cube.md`](nextgen_p2p_cube.md) and [`nextgen_artemis_cube.md`](nextgen_artemis_cube.md). That is now intentional, not merely a sequencing gap.

## Current Route Forward

No chain-grain `_p2p` or `_artemis` rollups are planned. The forward path is:

1. Use the supported chain-grain cubes for `_raw` / `_scrubbed` metrics.
2. Remove `_p2p` and `_artemis` QH / production metric consumers during cleanup.
3. Preserve legacy facts and methodology docs for historical reference.
4. Reopen this topic only if `_p2p` or `_artemis` is re-ratified as a nextgen product semantic.

## Historical Rebuild Sketch If Re-Ratified

If `_p2p` or `_artemis` is reintroduced, sequence after the corresponding contract-grain cube lands:

1. **p2p chain-grain cube** (after `agg_daily_evm_token_transfer_metrics_p2p` ships): `agg_daily_evm_token_metrics_chain_p2p.sql` — chain×date grain with the same column shape as `agg_daily_evm_token_metrics_chain` (`transfer_volume_usd`, `transfer_count`, `unique_transactions`, `unique_senders`, `unique_receivers`) computed from `vw_evm_token_transfers_labeled` filtered to the p2p universe (both sides circulating + both wallets).

2. **artemis chain-grain cube** (after `agg_daily_evm_token_transfer_metrics_artemis` ships): same pattern. Requires the labels-dim integration prerequisite.

3. **Parity siblings** for each (legacy methodology applied at chain grain — mirrors the contract-grain parity cubes one-to-one).

4. **Comparison-view thinning**: once chain-grain cubes ship, the corresponding arms in `agg_comparison_chain_date.sql` can flip from inline re-derivation to SELECT-from-cube. Today the chain-grain DAU arms already source from the chain-grain "all" cube (`dau_nextgen` reads `unique_senders`); p2p + artemis arms would follow the same flip pattern once their cubes exist.

## Tracking

No active implementation tracking. Rebuild depends on a future ratify that reverses the `_p2p` / `_artemis` sunset.

## Cross-refs

- Definition: [`../definitions/transfer_volume_p2p.md`](../definitions/transfer_volume_p2p.md), [`../definitions/transfer_volume_artemis.md`](../definitions/transfer_volume_artemis.md), [`../definitions/dau.md`](../definitions/dau.md)
- Upstream gaps: [`nextgen_p2p_cube.md`](nextgen_p2p_cube.md), [`nextgen_artemis_cube.md`](nextgen_artemis_cube.md)
- Existing chain-grain pattern (all): `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_metrics_chain.sql`, `agg_daily_evm_token_supply_chain.sql`
- Existing parity chain-grain (all): `nextgen_dbt/models/metrics/evm/parity/parity_agg_daily_evm_token_metrics_chain.sql`
- Comparison cube: `nextgen_dbt/models/quality_hub/comparison/agg_comparison_chain_date.sql`
