# No dedicated tokenholder_count cube

`stablecoin_tokenholder_count` is currently surfaced as the `holder_count` column on `agg_daily_evm_token_supply` (and the chain-grain sibling `agg_daily_evm_token_supply_chain`) rather than as a dedicated cube. Adequate for Phase 1 access patterns; promotion to a dedicated cube is on the table if cardinality or query patterns shift.

## Why not yet

The holder count is computed *inside* the supply cube's `daily_supply` aggregate against the same forward-filled snapshot used for `supply_usd`:

```sql
-- nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_supply.sql:228-235
sum(case when is_wallet then balance_usd else 0 end) as p2p_supply_usd,
sum(case when is_wallet then balance_native else 0 end)::float as p2p_supply_native,
-- Distinct-count discipline: holder counts are recomputed fresh at this grain
-- against the per-address forward-filled source. balance_native > 0 is already
-- filtered above, so `count(distinct address) suffices.
count(distinct address) as holder_count,
count(distinct case when is_wallet then address end) as p2p_holder_count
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
