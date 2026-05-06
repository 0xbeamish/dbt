# NextGen Tech Debt TODO

> **Status (2026-05-06):** Original scan dated 2026-02-16. Many items have been resolved since the scan; the linked plan directory (`documentation/planning/tech_debt/nextgen-chains_2026-02-16/`) is no longer in the tree. A re-scan is recommended before treating any remaining checkbox as authoritative. Statuses below reflect a 2026-05-06 spot-check, not a fresh inventory.

## P0 — Build Blockers

- [x] **Fix stale override columns in `fact_evm_events.sql`** — RESOLVED. File refactored to use `{{ gold_columns('evm', 'events') }}` and `{{ build_evm_union_all_sql(...) }}`; the override column references no longer exist.
- [x] **Fix stale override columns in `fact_evm_decoded_events.sql`** — RESOLVED. File at `nextgen_dbt/models/core/evm/fact_evm_decoded_events.sql` (path moved from `chains/evm/_all/`) has zero references to `has_override` / `override_event_type` / `override_decoded_log`.

## P1 — Gold Layer Duplication (originally 81 near-identical files; now ~109 with chain growth)

- [x] **Create utility macros** — `gold_columns` macro exists at `macros/evm/gold_columns.sql` and is used by per-chain Gold models. Other utility macros (chain assignment, topic data, gwei→wei, etc.) live under `macros/evm/` and `macros/providers/` — re-scan to confirm coverage.
- [x] **Gold Events / Transactions / Blocks / Traces templates** — Per-chain Gold models are now thin wrappers around `{{ gold_columns('evm', '<fact_type>') }}` (verified on a sample). Re-scan to confirm 100% coverage across all 109 files.

## P2 — Bronze + Config Gaps

- [ ] **Extract row hash macro** — `build_source_row_hash()` from Bronze files. Status not re-verified.
- [ ] **Add `cluster_by`** to models missing it. Status not re-verified.
- [ ] **Add `tags`** to models (`["layer", "chain"]`). Status not re-verified.
- [ ] **Add `on_schema_change`** to all models. Status not re-verified.

## P3 — Documentation Cleanup

- [x] **Create schema.yml** for unified models — `models/chains/evm/_all/schema.yml` exists (path uses underscore prefix, not the `all/` mentioned in original scan).
- [ ] **Fix stale macro name** in RAW comments (`date_based_incremental_filter` → `build_date_cte_filter`). Status not re-verified.
- [ ] **Trim phantom column comments** in Bronze trace files. Status not re-verified.

## Execution Order

The original phased plan (PR 01-09) has been substantially executed; the remaining open items above are independent and can be tackled in any order. Re-scan recommended to confirm scope before opening new PRs.
