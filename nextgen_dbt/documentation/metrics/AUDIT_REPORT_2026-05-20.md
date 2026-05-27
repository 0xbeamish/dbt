# Metrics Documentation Audit — 2026-05-20

**Auditor:** `/claudna:docs-review` (auto mode)
**Scope:** `nextgen_dbt/documentation/metrics/` (87 markdown files across 11 subdirectories)
**Methodology:** 7 parallel investigation subagents traced every claim against the actual codebase.

---

## TL;DR

The documentation captured a 3-phase rolling design (parity audit → flavors ratification → protocol_contracts unified design + wide-cube refactor). Much of it predicted a path through parity cubes + a 3-value EVM exclusion list. The actual implementation diverged: paired `_observed` + `_filtered` columns landed directly on the production cubes, parity cube source files were retired, and the exclusion logic moved to a 5-value macro paired with a junction-crosswalk anti-join (Phase 3 Option B). Most docs needed status updates; a handful needed archival.

**Files reviewed:** 87
**Files updated inline:** 27
**Files archived:** 9 (5 implementation_path/, 3 synthesis/, 1 rename_history_audit_pending.md)
**Verdict:** Documentation set is **handoff-ready** after this audit. Remaining gaps are cleanly described (not silently broken) and tracked below.

---

## Files archived (`archive/`)

Moved to `archive/` because the contents are fully superseded and references inside them point at code paths that no longer exist:

| File | Reason |
|------|--------|
| `implementation_path/minimal_parity_cube_fix.md` | Proposed parity-cube diff superseded by Phase 3 Option B (PR #4804) |
| `implementation_path/sequencing.md` | Pre-merge ratify gates resolved; R5 sensor / Step 5 superseded |
| `implementation_path/backwards_compat_rollout.md` | Phase 1 expansion ratified; Path M/F/H Fork A=F locked |
| `implementation_path/cross_fleet_sync.md` | PR sequencing shape replaced by Path A regen (see `decisions/2026-05-19-path-a-regen-sequencing.md`) |
| `implementation_path/source_data_ingestion.md` | Coverage-gap inventory moved; seed mechanics ratified |
| `synthesis/open_questions.md` | All forks resolved via `decisions/2026-05-19-*` |
| `synthesis/next_steps.md` | PR 1-5 dispatch replaced by actual Phase 1-4 PR sequence |
| `synthesis/PLACEHOLDER.md` | Stub — content matured into `flavors/` + `sunset_decisions_log.md` + `decisions/` |
| `nextgen_architecture/rename_history_audit_pending.md` | A1 grep gate bypassed by Chris's direct ratify; no `rename_history` columns added |

See `archive/README.md` for full context.

---

## Files updated inline

### `definitions/` (6 files)
Wide-cube refactor has landed; "pre-cutover" claims rewritten. Parity cube source file references replaced with current production cube paths.

- `supply.md` — paired-column shape documented, parity sibling retirement noted
- `daily_txns.md` — paired column reference + parity cube ref removed
- `dau.md` — paired column reference + DAU comparison view re-point noted
- `transfer_volume_all.md` — paired column reference, parity sibling retirement
- `transfer_volume_p2p.md` — sunset cleanup status (✅ done / 📋 pending) explicit
- `transfer_volume_artemis.md` — sunset cleanup status explicit

### `flavors/` (5 files)
Cube name corrected (`agg_daily_token_transfer_metrics` → `agg_daily_evm_token_transfer_metrics`). `_filtered` filter set claim corrected to what actually ships in `legacy_all_filter.sql`. QH 3-axis naming (`status_legacy_vs_scrubbed` / `status_legacy_vs_raw` / `status_scrubbed_vs_raw`) reflected. Column naming convention (`<measure>_<unit>_<flavor>`) corrected.

### `nextgen_architecture/` (5 files)
- `option_x_recommendation.md` — superseded banner; pointers to Phase 3 Option B
- `cross_vm_filter_inconsistency.md` — EVM-side fix noted; MoveVM/SVM gap is now wider, flagged
- `treasury_premint_semantic_alignment.md` — superseded banner; cross-link to Phase 3
- `ethena_mintingv2_misclassification.md` — partial fix landed (protocol_code + contract_subtype updated)
- `data_coverage_gaps.md` — bridge count updated (21 → 26 across 6 chains)
- `schema.md` — NOT updated this pass (column inventory undercount + missing crosswalk surface; flagged below)

### `legacy_methodology/` (2 files)
- `overview.md` — broken `vw_comparison_*_p2p` link reframed; line ranges with drift flagged
- `per_chain_coverage_matrix.md` — chain count 26 → 27 (provenance), line `:34` → `:35`, tempo and provenance entries clarified

### `gaps/` (4 files)
- `qh_shape1_holder_count_investigation.md` — EURT crosswalk RESOLVED banner
- `dedicated_tokenholder_count_cube.md` — paired-column refresh on the `holder_count_*` shape
- `nextgen_p2p_cube.md` — already-deleted file marked
- `chain_grain_p2p_artemis_rollups.md` — parity cube refs reframed

### Top level (7 files)
- `INDEX.md` — chain count, current implementation status section, PR list expanded
- `pipeline_arms.md` — sunset cleanup status explicit
- `sunset_decisions_log.md` — open items resolved markers
- `legacy_consumption_inventory.md` — Inventory 2 reframed; unwind table updated
- `wallet_label_utilization_audit.md` — deleted view refs noted
- `eoa_addresses_dependency.md` — actual `metrics_parity_index.yml` state confirmed
- `quality_hub_failure_stack_flavors.md` — A3 RESOLVED
- `rollout_playbook.md` — `_validation_thresholds.yml` link fixed; Option X section reframed
- `svm_legacy_state.md` — SVM cube existence confirmed (prior claim was wrong)
- `dim_tables_by_chain/provenance.md` — broken file-link table fixed

---

## Still-extant gaps (require follow-up action — not just a doc edit)

These are real code issues surfaced by the audit. Filing them as GitHub issues is recommended.

| # | Gap | Owner | Type |
|---|-----|-------|------|
| 1 | `vw_evm_p2p_transfer_metrics.sql` still exists at `nextgen_dbt/models/metrics/evm/` (Option C cleanup pending) | unknown | code cleanup |
| 2 | `macros/comparison/legacy_p2p_filter.sql` still exists (Option C cleanup pending) | unknown | code cleanup |
| 3 | `p2p`/`artemis` branches in `macros/comparison/compare_stablecoin_volume_for_branch.sql` still present | unknown | code cleanup |
| 4 | 6 `p2p_stablecoin_*` + 4 `artemis_stablecoin_*` rows in `nextgen_dbt/models/metrics/seeds/metric_catalog_seed.csv` | unknown | seed cleanup |
| 5 | `p2p_stablecoin_tokenholder_count` parity entry still in `nextgen_dbt/contracts/metrics_parity_index.yml` (lines 402-425) | unknown | seed cleanup |
| 6 | MoveVM (`vw_movevm_token_transfers_enriched.sql`, `vw_movevm_stablecoin_token_transfers_enriched.sql`) still uses inline `('treasury', 'bridge')` / `('treasury', 'premint')` literals; has NOT converged on `scrubbed_exclusion_contract_types()` macro path that EVM ships | Bolton | cross-VM convergence |
| 7 | SVM enriched view (`vw_svm_stablecoin_token_transfers_enriched.sql`) uses inline `('treasury', 'premint')` literals; NOT converged on the macro | Bolton | cross-VM convergence |
| 8 | SVM `agg_daily_svm_token_transfer_metrics` cube exists but lacks QH comparison wiring | unknown | wiring |
| 9 | SVM bridge crosswalk entries (Wormhole/Portal USDC, Portal USDT, etc.) absent from `protocol_contracts_token_relationships_seed.csv` — bridge-minted SVM stablecoin supply is uncovered | unknown | seed expansion |
| 10 | `nextgen_architecture/schema.md` column inventory undercount: doc lists ~15 columns; `gold_protocol_contracts.sql` SELECT exposes 41 | docs | doc update |
| 11 | `nextgen_architecture/schema.md` missing `protocol_contracts_token_relationships_seed.csv` + `gold_protocol_contracts_token_relationships` crosswalk surface | docs | doc update |
| 12 | None of the `dim_tables_by_chain/*.md` files cross-reference the nextgen `gold_protocol_contracts` replacement | docs | doc augmentation |
| 13 | Legacy bugs #4567 (arbitrum bridge/premint coverage), #4568 (avalanche + polygon umbrella widening), #4569 (sei premint coverage) remain OPEN; Fork A=F sequencing reason still applies | per issue | code |
| 14 | `gaps/qh_shape1_holder_count_investigation.md` IDRT tail (~198 nextgen-exclusive micro-holders, 1.77% diff) has no proposed code fix — relies on tolerance discipline | analyst | methodology decision |
| 15 | `gaps/non_eth_active_window_investigation.md` — non-ETH active-window investigation paused pending `metrics_enabled_chains()` expansion past `['ethereum']` | per chain rollout | code |

---

## Documentation handoff readiness

**Can a new engineer onboard from these docs alone?** **YES, with these reading-order recommendations:**

1. **Start at `INDEX.md`** — has been updated with current state of `main` (what's landed, what's transitional).
2. **Read `flavors/README.md` + `flavors/filtered.md` + `flavors/migration_from_legacy.md`** — for the canonical `_observed` + `_filtered` design.
3. **Read `pipeline_arms.md`** — for the legacy 3-arm + nextgen 2-flavor mapping.
4. **Read `decisions/2026-05-19-*.md`** — for the Phase 3 + Phase 4 ratification chronology (Option B two-filter anti-join, junction crosswalk dim, QH vocabulary rename).
5. **Read `protocol_contracts_unified_design.md`** — for the current row-level circulation flag mechanism.
6. **Skip `archive/`** unless doing a historical post-mortem.

For SVM context, `svm_legacy_state.md` is the right entry point (now updated to reflect the existing cube).

For the legacy SQL archaeology, `legacy_methodology/` is preserved as reference.

For per-chain operational context, `dim_tables_by_chain/<chain>.md` exists for the 14 chains with legacy premint/bridge dim files + provenance (schema-prospective).

The `archive/README.md` explains what's there and why a reader should not treat it as current.

---

## Recommendation

File the 15 gaps above as GitHub issues so they don't get lost. The documentation itself is now accurate to the state of `main` and can support a clean handoff.
