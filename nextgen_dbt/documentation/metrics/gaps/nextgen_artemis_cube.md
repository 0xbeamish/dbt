# Historical `_artemis` Cube Investigation — Superseded

**Status:** superseded reference. The current ratified route is `_raw` + `_scrubbed`; `_artemis` is **sunset from nextgen QH / production metric consumption**. Do not use this page as an implementation plan.

There is no production cube in `nextgen_dbt/models/metrics/cubes/` that surfaces the artemis-labeled MEV-filtered transfer slice. Under the current flavor plan, that absence is intentional. Legacy emits `stablecoin_transfer_volume_artemis` + `stablecoin_artemis_daily_txns` via the `stablecoin_metrics_artemis` macro, which joins `dim_all_addresses_labeled_gold` for MEV/CEX/MM classification and applies a three-CTE filter chain.

## What `_artemis` Was

Legacy `_artemis` is a separate pipeline arm layered on the `_all` transfer universe:

- Legacy metric macro: `macros/stablecoins/stablecoin_metrics_artemis.sql`
- Legacy labels dim: `models/dimensions/dim_all_addresses_labeled_gold.sql`
- Legacy output fact: `fact_<chain>_stablecoin_metrics_artemis`
- Distinguishing filters: MEV exclusion, intra-CEX / market-maker same-app tx exclusion, and rank-1 max-transfer-per-transaction collapse.

Those filters are intentionally **not** inherited by `_scrubbed`. `_scrubbed` mirrors legacy `_all`, not legacy `_artemis`.

## Current Route Forward

No nextgen `_artemis` production cube is planned. The forward path is:

1. Ship paired `_raw` + `_scrubbed` columns for the supported stablecoin metrics.
2. Keep labeled-view fields available for analysis where they already exist.
3. Remove `_artemis` metric-tier consumers from QH, metric catalog, parity tests, and production rollups during cleanup.
4. Preserve legacy `_artemis` facts and methodology docs for historical reference.

Consumers needing exact legacy `_artemis` values should query the legacy facts. There is no `_scrubbed` or `_raw` rewrite that preserves the rank-collapse and legacy label-dim semantics.

## Why It Was Not Carried Forward

Carrying `_artemis` forward would require both a product ratify and labels-dim parity:

1. **Labels dim parity is incomplete.** Legacy's `dim_all_addresses_labeled_gold` carries `(artemis_application_id, artemis_category_id, artemis_sub_category_id)` for labeled addresses. Nextgen's address-labels tree has a different taxonomy and coverage profile.
2. **MEV category mapping is undefined on nextgen.** The legacy `WHERE lower(from_category) != 'mev'` predicate has no direct nextgen analog unless the legacy taxonomy is preserved or mapped.
3. **Rank-1 collapse is a distinct methodology choice.** It is not a data-quality filter and should not silently enter `_scrubbed`.

## Historical Rebuild Sketch If Re-Ratified

The following is retained only so future readers understand the shape that was considered. It is **not** the active plan.

**Step 1 — labels-dim integration**:
- Decide whether to:
 - (a) Ingest `dim_all_addresses_labeled_gold` into the nextgen substrate as a new dim under `nextgen_dbt/models/dimensions/address_labels/legacy_artemis_taxonomy/` (keeps the two taxonomies side-by-side; legacy methodology mirrored verbatim).
 - (b) Map the legacy taxonomy into the nextgen address-labels schema and extend the nextgen dim to carry the missing fields (single dim; requires schema coordination).
- The deliverable is a nextgen-side view (e.g., `vw_evm_address_labels_artemis_taxonomy`) that exposes `(address, chain, artemis_application_id, artemis_category_id, artemis_sub_category_id)` matching legacy semantics.

**Step 2 — cube + parity sibling**:
- New cube: `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_transfer_metrics_artemis.sql`
 - Joins the new labels-taxonomy view.
 - Applies the three CTE filters (MEV exclusion, intra-CEX/MM exclusion, max-transfer-per-tx).
 - Columns: `transfer_volume_usd_artemis`, `transfer_count_artemis`.

- New parity sibling: `parity_agg_daily_evm_token_transfer_metrics_artemis.sql` — mirrors legacy methodology over nextgen substrate (or equivalently: applies the same three CTE filters with the cent-perfect predicate set).

**Step 3 — comparison view + chain-grain rollups** (analogous to the all/supply rollout).

## Tracking

No active implementation tracking. Rebuild requires a new ratify pass that explicitly reverses the `_artemis` sunset and chooses a labels-dim integration path.

## Cross-refs

- Definition: [`../definitions/transfer_volume_artemis.md`](../definitions/transfer_volume_artemis.md)
- Legacy macro: `macros/stablecoins/stablecoin_metrics_artemis.sql`
- Legacy dim: `models/dimensions/dim_all_addresses_labeled_gold.sql`
- Nextgen labels tree: `nextgen_dbt/models/dimensions/address_labels/`
- Related gap: [`chain_grain_p2p_artemis_rollups.md`](chain_grain_p2p_artemis_rollups.md)
- Cross-fleet coord if re-ratified: any labels-dim integration touches the dimensions stack — coordinate with the dimensions owner before sequencing.
