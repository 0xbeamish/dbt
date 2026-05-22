# Protocol Migration Planning

This folder is the lightweight handoff artifact for the nextgen protocol migration review.

It intentionally contains one data file plus this README:

- `protocol_migration_final_decisions.csv` - one row per protocol/asset with the final effective decision and the most important context needed to continue the migration planning work.

## Decision Semantics

`final_decision` is the effective decision after applying review overrides:

1. If `review_status = decision_changed` and an override decision exists, use the override decision.
2. Else use the base tracker decision.

Valid values:

- `migrate` - should be migrated to nextgen.
- `do_not_migrate` - should not be migrated as part of this pass. Preserve historical data where useful.
- `unsure` - needs architecture, customer, usage, or implementation review before a final call.

## Current Counts

- migrate: 238
- do_not_migrate: 133
- unsure: 152
- total: 523

## Important Fields

- `protocol_id`: protocol/asset slug.
- `final_decision`: effective migration decision.
- `decision_source`: `base_tracker`, `review_approved`, or `review_override`.
- `priority`: rough migration priority, with P0/P1 indicating institutional, customer, or strategic importance.
- `protocol_type` and `triage_bucket`: grouping fields for filtering and review.
- `decision_rationale`: PR-safe rationale for the current decision.
- `next_step`: implementation or review context.
- `hard_obligation_sources`: Trailblaze/Fidelity/initial-nextgen flags that explain why an asset may need extra care.
- `legacy_project_dir_exists` and `legacy_ez_metric_models`: where the legacy implementation lives.

## Caveats

- `do_not_migrate` is not a deletion instruction. Some killed assets still have useful historical data that should persist.
- Stablecoin and RWA macro-wrapper models are intentionally architecture-sensitive. Many are held as `unsure` or killed because the desired nextgen design should scale through data/config, not one model per asset.
- Some P0/P1 rows are intentionally marked `do_not_migrate` after review. Check `decision_rationale`, `hard_obligation_sources`, and `legacy_ez_metric_models` before removing anything operationally.
- The interactive review app used during triage is not included here. This CSV is designed to be easy to load into a notebook, spreadsheet, or quickly generated UI.
