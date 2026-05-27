> **📍 Pipeline arm:** daily_txns derives from the `_all` arm (same per-row filter universe as `transfer_volume_all`). See [`../pipeline_arms.md`](../pipeline_arms.md) for the 3-arm framework. **Nextgen equivalent:** paired `transfer_count_observed` + `transfer_count_filtered` columns on the production cube (wide-cube refactor has landed).

---

# `stablecoin_daily_txns`

Count of stablecoin transfer events per (date, chain, contract) — every row in `fact_<chain>_stablecoin_transfers` with `transfer_volume > 0` contributes 1. Legacy uses a defensive `CASE WHEN from_address IS NOT NULL THEN 1` formulation; effectively a `COUNT(*)` on the filtered transfer rows.

## Legacy `_all` arm

Source: [`macros/stablecoins/stablecoin_metrics_all.sql:34-40`](../../../macros/stablecoins/stablecoin_metrics_all.sql) — same per-chain macro that emits `stablecoin_transfer_volume`. The `daily_txns` aggregation is computed alongside the volume in the same GROUP BY:

```sql
-- macros/stablecoins/stablecoin_metrics_all.sql:33-40
sum(transfer_volume) as stablecoin_transfer_volume
, sum(
    case
        when stablecoin_transfers.from_address is not null
        then 1
        else 0
    end
) as stablecoin_daily_txns
```

The defensive `from_address IS NOT NULL` check is a no-op in practice (mint events have `from_address = '0x000...000'`, not NULL) — it's effectively `COUNT(*)` over the filtered universe. Grain: (date, from_address, contract, symbol).

## Nextgen

Production cube [`agg_daily_evm_token_transfer_metrics.sql`](../../models/metrics/evm/cubes/agg_daily_evm_token_transfer_metrics.sql) emits paired columns:

```sql
-- nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_transfer_metrics.sql (paired-column shape)
sum(amount_usd) as transfer_volume_usd_observed,
sum(amount_native)::float as transfer_volume_native_observed,
count(*) as transfer_count_observed,
-- paired _filtered columns via legacy_all_filter() macro
sum(amount_usd_legacy) as transfer_volume_usd_filtered,
sum(amount_native_legacy)::float as transfer_volume_native_filtered,
count(case when amount_usd_legacy > 0 then 1 end) as transfer_count_filtered,
```

Chain-grain pair: `transfer_count_observed` + `transfer_count_filtered` on `agg_daily_evm_token_metrics_chain.sql` (the `_filtered` variant additionally excludes `transfer_category IN ('mint','burn')` per PR #4594). The parity-cube sibling has been retired in favor of this paired-column shape.

## Drift expectation

- **Production vs legacy (lg ↔ nx)**: cent-perfect on the universe of stablecoin transfers — both count every transfer row with positive volume. Any drift would point to upstream extraction differences (token-transfer extraction completeness, dedup discipline) rather than methodology delta.
- **Parity vs legacy (lg ↔ parity)**: cent-perfect when `reserve_balance_zeroing` mint/burn-zeroing aligns with legacy's premint/bridge address universe. The two diverge on rows where `reserve_address_exclusion`'s broader umbrella (`peg_stability_mechanism`, `premint`) catches addresses that legacy's narrower premint-only zeroing misses.

## Status

**Phase 1 covered**. The metric is a direct `COUNT(*)` over the same filter universe used for `transfer_volume_all` — no separate cube, no separate methodology decisions.

## Cross-refs

- Pipeline arms framework: [`../pipeline_arms.md`](../pipeline_arms.md)
- Production cube: `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_transfer_metrics_chain_contract.sql`
- Transfer-type cube: `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_transfer_metrics_chain_contract_transfer_type.sql`
- Quality Hub adapter: `nextgen_dbt/macros/quality_hub/quality_hub_preferred_comparison_source_rows.sql`
- Related: [`transfer_volume_all.md`](transfer_volume_all.md) (shares the same filter universe)
- Rollout sequencing: [`../rollout_playbook.md`](../rollout_playbook.md) §F
