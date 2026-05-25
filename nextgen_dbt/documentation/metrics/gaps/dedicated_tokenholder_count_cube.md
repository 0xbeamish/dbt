# No dedicated tokenholder_count cube

> **⚠️ Post-#4988 supersession (column shape).** This gap doc describes the pre-component-enumeration shape (`holder_count_raw` / `holder_count_scrubbed` / `holder_count_dust_filtered` triple). PR #4988 replaced the holder-count surface with component-enumeration: `total_holders` + 5 component triples (`bridged_holders`, `treasury_holders`, `premint_holders`, `peg_stability_holders`, `wrap_mint_holders`) on `agg_daily_evm_supply_metrics_chain_contract` (renamed from `agg_daily_evm_token_supply`). The `_dust_filtered` flavor is dropped entirely; circulating-style holders are DERIVED via the `circulating_residual('holders')` macro at the comparison-view layer. The gap framing below ("no dedicated cube, supply cube carries holder columns") still holds — holder counts still ship inside the supply cube — only the column shape changed. See [`../nextgen_architecture/quality_hub_data_structure.md`](../nextgen_architecture/quality_hub_data_structure.md) §3 for the canonical current shape.

`stablecoin_tokenholder_count` is currently surfaced as the holder-related columns on `agg_daily_evm_supply_metrics_chain_contract` (and the chain-grain sibling `agg_daily_evm_supply_metrics_chain_asset_class`) rather than as a dedicated cube. Adequate for Phase 1 access patterns; promotion to a dedicated cube is on the table if cardinality or query patterns shift.

## Why not yet

The holder count is computed *inside* the supply cube's `daily_supply` aggregate against the same forward-filled snapshot used for the supply totals. The post-#4988 shape is component-enumeration — `total_holders` + 5 component triples — replacing the prior three-flavor `_raw` / `_scrubbed` / `_dust_filtered` ladder (PR #4736 had earlier retired the `_p2p` mirror columns + the `eoa_addresses` join that backed them):

```sql
-- pre-#4988 shape (HISTORICAL — no longer current):
-- count(distinct address) as holder_count_raw,
-- count(distinct case when is_circulating_for_this_token then address end) as holder_count_scrubbed,
-- count(distinct case when balance_native > 0.01 then address end) as holder_count_dust_filtered,

-- current shape (post-#4988):
count(distinct address) as total_holders,
count(distinct case when is_bridged       then address end) as bridged_holders,
count(distinct case when is_treasury      then address end) as treasury_holders,
count(distinct case when is_premint       then address end) as premint_holders,
count(distinct case when is_peg_stability then address end) as peg_stability_holders,
count(distinct case when is_wrap_mint     then address end) as wrap_mint_holders,
```

Materializing the holder count alongside supply on the same grain is cheap (shares the CTAS staging step), preserves alignment between the two metrics (they're computed against the same row set), and avoids duplicating the forward-fill infrastructure. The chain-grain sibling does the same.

A *dedicated* `agg_daily_evm_token_holder_count` cube would be appropriate if:

1. **Query patterns diverge.** Today most consumers want both supply + holder count for the same (date, chain, contract) — joining is wasteful when both can come from one row. If a dominant access pattern emerged that wanted holder counts without supply (e.g., a holder-distribution drilldown that doesn't care about balance totals), splitting could simplify those queries.
2. **Cardinality outgrows the supply cube.** Holder counts on stablecoins are bounded — tens of millions of distinct holders per token at most. The supply cube has no cardinality pressure today.
3. **Methodology forks emerge.** If a "holder count with strict-p2p filter" semantic ratifies (currently no such ask), it'd need its own cube — but the existing `p2p_holder_count` column on the supply cube covers the EOA-only case adequately.

Per ratified design this is flagged as "adequate for Phase 1" — no immediate driver.

## Path to resolve

If/when a driver emerges:

- New cube: `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_holder_count.sql` reading the same forward-filled snapshot as the supply cube, emitting `holder_count` + `p2p_holder_count` at the same grain.
- Parity sibling: `parity_agg_daily_evm_token_holder_count.sql` (assuming the parity Fork F semantic applies — same case-flip pattern as the supply parity cube).
- Migrate downstream consumers off `agg_daily_evm_token_supply.holder_count` to the new cube.

The migration cost is non-trivial — every comparison view, every metrics-mart consumer that reads `holder_count` needs an updated ref. Not worth doing until a driver justifies the churn.

## Tracking

Tracking-only as of 2026-05-14 — no GitHub issue filed. Re-evaluate if/when downstream patterns shift.

## Cross-refs

- Definition: [`../definitions/tokenholder_count.md`](../definitions/tokenholder_count.md)
- Current source (column on supply cube): `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_supply.sql:234`
- Chain-grain: `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_supply_chain.sql`
- Parity column: `parity_agg_daily_evm_token_supply.parity_holder_count`
- Comparison view: `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_tokenholder_count.sql`
