# No dedicated tokenholder_count cube

`stablecoin_tokenholder_count` is currently surfaced as the paired `holder_count_raw` / `holder_count_scrubbed` / `holder_count_dust_filtered` columns on `agg_daily_evm_token_supply` (and the chain-grain sibling `agg_daily_evm_token_supply_chain`) rather than as a dedicated cube. Adequate for Phase 1 access patterns; promotion to a dedicated cube is on the table if cardinality or query patterns shift.

## Why not yet

The holder count is computed *inside* the supply cube's `daily_supply` aggregate against the same forward-filled snapshot used for `supply_usd_*`. The shape is the three-flavor `_raw` / `_scrubbed` / `_dust_filtered` ladder (PR #4736 retired the `_p2p` mirror columns + the `eoa_addresses` join that backed them):

```sql
-- nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_supply.sql (paired-column shape)
count(distinct address) as holder_count_raw,
count(distinct case when is_circulating_for_this_token then address end) as holder_count_scrubbed,
count(distinct case when balance_native > 0.01 then address end) as holder_count_dust_filtered,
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
