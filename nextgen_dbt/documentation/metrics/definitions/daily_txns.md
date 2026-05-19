> **📍 Pipeline arm:** daily_txns derives from the `_all` arm (same per-row filter universe as `transfer_volume_all`). See [`../pipeline_arms.md`](../pipeline_arms.md) for the 3-arm framework. **Nextgen equivalent:** `transfer_count` column on the production cube (will be paired with a `_scrubbed`-flavored variant post-Phase-2 cutover).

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

Production: column [`transfer_count` on `agg_daily_evm_token_transfer_metrics.sql:152`](../../models/metrics/evm/cubes/agg_daily_evm_token_transfer_metrics.sql):

```sql
-- nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_transfer_metrics.sql:150-155
sum(amount_usd) as transfer_volume_usd,
sum(amount_native)::float as transfer_volume_native,
count(*) as transfer_count,
count(distinct transaction_hash) as unique_transactions,
count(distinct from_address) as unique_senders,
count(distinct to_address) as unique_receivers,
```

Chain-grain `transfer_count`: column on `agg_daily_evm_token_metrics_chain.sql:120`.

Parity sibling (current, pre-cutover): `transfer_count` column on [`parity_agg_daily_evm_token_transfer_metrics`](../../models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics.sql) — applies Fork F CASE-WHEN to zero rows where either side is a reserve address (`is_from_address_circulating AND is_to_address_circulating`).

Post-Phase-2 cutover (per [`../flavors/migration_from_legacy.md`](../flavors/migration_from_legacy.md)), the production cube will gain paired `transfer_count_raw` + `transfer_count_scrubbed` columns mirroring the transfer-volume pattern.

## Drift expectation

- **Production vs legacy (lg ↔ nx)**: cent-perfect on the universe of stablecoin transfers — both count every transfer row with positive volume. Any drift would point to upstream extraction differences (token-transfer extraction completeness, dedup discipline) rather than methodology delta.
- **Parity vs legacy (lg ↔ parity)**: cent-perfect when Fork F mint/burn-zeroing aligns with legacy's premint/bridge address universe. The two diverge on rows where Fork C5's broader umbrella (`peg_stability_mechanism`, `premint`) catches addresses that legacy's narrower premint-only zeroing misses.

## Status

**Phase 1 covered**. The metric is a direct `COUNT(*)` over the same filter universe used for `transfer_volume_all` — no separate cube, no separate methodology decisions.

## Cross-refs

- Pipeline arms framework: [`../pipeline_arms.md`](../pipeline_arms.md)
- Production cube: `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_transfer_metrics.sql`
- Chain-grain: `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_metrics_chain.sql`
- Parity cube: `nextgen_dbt/models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics.sql`
- Comparison view: `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_transfer_count.sql`
- Related: [`transfer_volume_all.md`](transfer_volume_all.md) (shares the same filter universe)
- Rollout sequencing: [`../rollout_playbook.md`](../rollout_playbook.md) §F
