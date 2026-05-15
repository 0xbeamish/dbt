# No nextgen artemis-labeled cube

There is no production cube in `nextgen_dbt/models/metrics/cubes/` that surfaces the artemis-labeled MEV-filtered transfer slice. Legacy emits `stablecoin_transfer_volume_artemis` + `stablecoin_artemis_daily_txns` via the `stablecoin_metrics_artemis` macro, which joins `dim_all_addresses_labeled_gold` for MEV/CEX/MM classification and applies a three-CTE filter chain (MEV exclusion, intra-CEX/MM exclusion, max-transfer-per-tx).

## Why not yet

This is the biggest cross-stack gap — bridging it requires labels-dim parity, not just methodology mirroring.

1. **Labels dim parity is incomplete.** Legacy's `dim_all_addresses_labeled_gold` carries `(artemis_application_id, artemis_category_id, artemis_sub_category_id)` for ~hundreds of thousands of labeled addresses. Nextgen's `nextgen_dbt/models/dimensions/address_labels/` carries a separate taxonomy with different field shapes and lower coverage. The two are not 1:1 mappable today.
2. **MEV category mapping is undefined on nextgen.** The legacy `WHERE lower(from_category) != 'mev'` predicate has no direct nextgen analog because the nextgen labels dim doesn't expose an `artemis_category_id` field with `'mev'` as a possible value.
3. **Phase 1 + Phase 2 work was scoped to all/supply/holder/dau metrics with clean substrate-only methodology decisions.** The artemis metric pulls in a dim-integration concern that's out of scope for the current rollout.

Per Chris tg 3740 the gap is explicitly named on the Phase 3 candidate list. The labels-dim integration is the prerequisite, not the cube.

## Path to resolve

**Step 1 — labels-dim integration** (prerequisite, not the cube itself):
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

Tracking-only as of 2026-05-14 — no GitHub issue filed. Labels-dim integration is the bigger upstream concern; cube + parity follow.

Sequencing depends on the labels-dim path decision (a vs b above). No ETA until that's ratified.

## Cross-refs

- Definition: [`../definitions/transfer_volume_artemis.md`](../definitions/transfer_volume_artemis.md)
- Legacy macro: `macros/stablecoins/stablecoin_metrics_artemis.sql`
- Legacy dim: `models/dimensions/dim_all_addresses_labeled_gold.sql`
- Nextgen labels tree: `nextgen_dbt/models/dimensions/address_labels/`
- Related gap: [`chain_grain_p2p_artemis_rollups.md`](chain_grain_p2p_artemis_rollups.md)
- Cross-fleet coord: any labels-dim integration touches the dimensions stack — coordinate with the dimensions owner before sequencing.
