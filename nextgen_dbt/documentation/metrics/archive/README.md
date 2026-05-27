# Metrics Documentation — Archive

This directory contains documentation that has been **fully superseded** by the ratified `flavors/` design (Phase 3) and the chronological decisions in `../decisions/`. Files here are retained for historical context and audit trail — they should **not** be treated as live plans.

## Why archived

The metrics documentation was authored in three overlapping phases:

1. **Phase 2 (parity-audit lenses)** — multi-lens investigation of `_p2p` / `_artemis` / `_all` legacy methodology. The lens-fold-in produced `implementation_path/`, `synthesis/`, and parts of `nextgen_architecture/`.
2. **Phase 3 (ratified flavors)** — Chris ratified the `_raw` + `_scrubbed` flavor design, retiring `_p2p` and `_artemis` from QH/production consumption. See `../flavors/` and `../sunset_decisions_log.md`.
3. **Phase 4 (Option B two-filter anti-join)** — the protocol_contracts unified design with junction crosswalk + `scrubbed_exclusion_*()` macros shipped via PRs #4796, #4797, #4801, #4804, #4813, #4814, #4827, #4830. See `../decisions/2026-05-19-*.md`.

The Phase 2 plans + synthesis docs predicted a parity-cube-based path. The actual implementation diverged — parity cube source files were retired; paired `_observed` + `_filtered` columns landed directly on the production cubes; row-level exclusion moved to `vw_evm_token_transfers_enriched.sql` via the `scrubbed_exclusion_*()` macros. The archived docs still reference `models/metrics/evm/parity/parity_*.sql` paths that no longer exist.

## Contents

### `implementation_path/`
Phase 2 parity-cube fold-in plans (Samir Lens 4). Superseded by the actual Phase 3 + Phase 4 execution captured in `../decisions/2026-05-19-phase{1,2,3,4}-*.md`. The proposed `legacy_all_filter` case-expression diff was replaced by the Option B two-filter anti-join.

- `minimal_parity_cube_fix.md`
- `sequencing.md`
- `backwards_compat_rollout.md`
- `cross_fleet_sync.md`
- `source_data_ingestion.md`

### `synthesis/`
Cross-lens synthesis register (Lumbergh + Chris). Fork A=F, Fork B≈B3, Fork C (`pegkeeper → peg_stability_mechanism`), and Fork D have all been resolved. Resolutions live in `../decisions/2026-05-19-*.md`.

- `open_questions.md`
- `next_steps.md`
- `PLACEHOLDER.md` (stub — content materialized into `../flavors/decisions_log.md` + `../sunset_decisions_log.md` + `../decisions/`)

### `nextgen_architecture/`
- `rename_history_audit_pending.md` — the Peter A1 grep gate was bypassed by Chris's direct ratify. Outcome: keep `'premint'` for backward-compat, treat `'treasury'` + subtype as the canonical EVM pattern. No `rename_history` columns were added to `gold_protocol_contracts`. See `../decisions_log.md` and `../decisions/2026-05-19-pegkeeper-umbrella-rename.md`.

## Active forward-looking docs

For the current ratified design, see:

- `../INDEX.md` — entry point
- `../flavors/` — canonical `_raw` + `_scrubbed` design
- `../decisions/2026-05-19-*.md` — Phase 1-4 ratification chronology
- `../protocol_contracts_unified_design.md` — junction crosswalk + two-filter anti-join
- `../pipeline_arms.md` — legacy 3-arm + nextgen 2-flavor mapping
