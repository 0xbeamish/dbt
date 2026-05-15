# `stablecoin_transfer_volume_artemis`

Artemis-labeled MEV-filtered transfer volume — the "all" universe minus rows where either side is labeled MEV, minus intra-CEX/MM round-trips, deduped to the max-volume transfer per `tx_hash`. Surfaces "economically meaningful" transfer activity for analytics products.

## Legacy

Source: [`macros/stablecoins/stablecoin_metrics_artemis.sql:1-130`](../../../macros/stablecoins/stablecoin_metrics_artemis.sql) — per-chain macro invoked by `fact_<chain>_stablecoin_metrics_artemis`.

Three load-bearing filters layered on the "all" universe:

```sql
-- macros/stablecoins/stablecoin_metrics_artemis.sql:39-65
artemis_mev_filtered as (
    select ...
    from stablecoin_transfers st
    left join filtered_contracts dl on lower(st.from_address) = lower(dl.address)
    left join filtered_contracts dlt on lower(st.to_address) = lower(dlt.address)
    where lower(from_category) != 'mev' and lower(to_category) != 'mev'
),
artemis_cex_filters as (
    select distinct tx_hash
    from artemis_mev_filtered
    where from_app = to_app
        and lower(from_sub_category) in ('cex', 'market_maker')
),
artemis_ranked_transfer_filter as (
    select artemis_mev_filtered.*,
        row_number() over (partition by tx_hash order by transfer_volume desc) AS rn
    from artemis_mev_filtered
    where tx_hash not in (select tx_hash from artemis_cex_filters)
),
artemis_max_transfer_filter as (
    ...
    from artemis_ranked_transfer_filter
    where rn = 1
)
```

Joins `dim_all_addresses_labeled_gold` for the Artemis address labels (app + category + sub_category). The MEV exclusion is a direct WHERE on `from_category != 'mev'`; the intra-CEX/MM filter is a transaction-level exclusion (whole `tx_hash` dropped if both sides resolve to the same CEX or market_maker app); the max-transfer-per-tx rule collapses multi-leg transactions to a single representative leg.

## Nextgen

**No production artemis cube exists today.** The MEV filter requires the `dim_all_addresses_labeled_gold` integration which lives in the legacy stack — nextgen would need to read the same dim (or a future labels integration) and apply equivalent CTE filters.

The nextgen labeled view (`vw_evm_token_transfers_labeled`) currently joins `gold_address_labels` (a different dim from `dim_all_addresses_labeled_gold`) and surfaces a `labeled_transfer_type` column, but the address-labels coverage doesn't yet line up with the Artemis MEV/CEX/MM taxonomy.

## Drift expectation

Not measurable today — no nextgen cube to compare against. Once a production artemis cube ships, parity will require:

1. Confirming the labels dim used by nextgen carries `(category, sub_category)` values that map cleanly to `dim_all_addresses_labeled_gold.artemis_category_id` + `artemis_sub_category_id`.
2. Mirroring the three CTE filters (MEV exclusion, intra-CEX/MM exclusion, max-transfer-per-tx) on the nextgen substrate.

## Status

**TBD — gap.** See [`../gaps/nextgen_artemis_cube.md`](../gaps/nextgen_artemis_cube.md).

Phase 3 candidate per Chris tg 3740. Requires labels-dim integration to land first.

## Cross-refs

- Legacy dim source: `models/dimensions/dim_all_addresses_labeled_gold.sql` (legacy tree)
- Nextgen labels dim: `nextgen_dbt/models/dimensions/address_labels/` (separate taxonomy; coverage gap)
- Comparison view: none today (no parity cube to compare against)
- Gap entry: [`../gaps/nextgen_artemis_cube.md`](../gaps/nextgen_artemis_cube.md)
- Chain-grain artemis gap: [`../gaps/chain_grain_p2p_artemis_rollups.md`](../gaps/chain_grain_p2p_artemis_rollups.md)
- Rollout sequencing: [`../rollout_playbook.md`](../rollout_playbook.md) (Phase 3 scope — not yet detailed).
