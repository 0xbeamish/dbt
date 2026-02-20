# NextGen Tech Debt TODO

Scanned 2026-02-16. Detailed plans: `documentation/planning/tech_debt/nextgen-chains_2026-02-16/`

## P0 — Build Blockers

- [ ] **Fix stale override columns in `fact_evm_events.sql`** (lines 82-84) — Remove `has_override`, `override_event_type`, `override_decoded_log`; add `additional_chain_metadata` → Plan: `01_fix-build-blocking-override-refs.md`
- [ ] **Fix stale override columns in `fact_evm_decoded_events.sql`** (lines 124-126, 224-250) — Refactor to use `additional_chain_metadata:decoded_event_data` path notation → Plan: `01_fix-build-blocking-override-refs.md`

## P1 — Gold Layer Duplication (81 near-identical files)

- [ ] **Create 5 utility macros** — `get_chain_assignment()`, `compute_topic_data()`, `get_builder_defaults()`, `gwei_to_wei()`, `extract_l1_fee()` → Plan: `02_create-utility-macros.md`
- [ ] **Gold Events template** — 22 files → 1 macro + thin wrappers → Plan: `03_gold-events-template.md`
- [ ] **Gold Transactions template** — 22 files → 1 macro + thin wrappers → Plan: `04_gold-transactions-template.md`
- [ ] **Gold Blocks template** — 20 files → 1 macro + thin wrappers (NULL-padding via feature flags) → Plan: `05_gold-blocks-template.md`
- [ ] **Gold Traces template** — 17 files → 1 macro + thin wrappers → Plan: `06_gold-traces-template.md`

## P2 — Bronze + Config Gaps

- [ ] **Extract row hash macro** — `build_source_row_hash()` from 88 Bronze files → Plan: `07_row-hash-macro.md`
- [ ] **Add `cluster_by`** to 240 models missing it → Plan: `08_add-config-properties.md`
- [ ] **Add `tags`** to 344 models (`["layer", "chain"]`) → Plan: `08_add-config-properties.md`
- [ ] **Add `on_schema_change`** to all 348 models → Plan: `08_add-config-properties.md`

## P3 — Documentation Cleanup

- [ ] **Create schema.yml** for unified models (`models/chains/evm/all/`) → Plan: `09_schema-yml-cleanup.md`
- [ ] **Fix stale macro name** in 20 RAW comments (`date_based_incremental_filter` → `build_date_cte_filter`) → Plan: `09_schema-yml-cleanup.md`
- [ ] **Trim phantom column comments** in 11 Bronze trace files → Plan: `09_schema-yml-cleanup.md`

## Execution Order

```
Phase 1 (parallel):    PR 01 (P0 fix) + PR 02 (utility macros)
Phase 2 (parallel):    PR 03 + 04 + 05 + 06 (Gold templates, after PR 02)
Phase 3 (independent): PR 07 (row hash macro)
Phase 4 (after 03-06): PR 08 (config properties)
Phase 5 (after 01):    PR 09 (schema + cleanup)
```
