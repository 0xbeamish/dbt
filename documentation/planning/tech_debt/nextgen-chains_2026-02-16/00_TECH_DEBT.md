# Tech Debt Inventory: nextgen_dbt/models/chains/

**Date:** 2026-02-16
**Branch:** `akhil/nextgen-god-branch`
**Scope:** 348 SQL models, ~84 schema.yml files across 20 chains, 3 providers, 4 layers

---

## Executive Summary

The NextGen dbt pipeline (RAW -> Bronze -> Silver -> Gold) has **2 build-blocking bugs**, **massive code duplication** (81 near-identical Gold files), and **configuration gaps** (240 models missing `cluster_by`, 344 missing `tags`). This document inventories all findings and provides a 9-PR remediation plan.

---

## Severity Scoring

| ID | Issue | Blast Radius | Complexity | Risk | Score |
|----|-------|-------------|-----------|------|-------|
| H1 | Stale override cols in `fact_evm_events.sql` | 1 file + downstream | Low | Build failure | **P0** |
| H2 | Stale override cols in `fact_evm_decoded_events.sql` | 1 file | Medium | Build failure | **P0** |
| H3 | Stale macro name in 20 RAW comments | 20 files | Trivial | Developer confusion | **P1** |
| M1 | Gold Events duplication (22 files) | 22 files | Medium | Drift/inconsistency | **P1** |
| M2 | Gold Transactions duplication (22 files) | 22 files | Medium | Drift/inconsistency | **P1** |
| M3 | Gold Blocks duplication (20 files) | 20 files | High | NULL-padding divergence | **P1** |
| M4 | Gold Traces duplication (17 files) | 17 files | Medium | Drift/inconsistency | **P1** |
| M5 | `chain_assignment` CTE duplication (87 files) | 87 files | Low | Copy-paste errors | **P2** |
| M6 | Row hash duplication (88 files) | 88 files | High | Hash inconsistency | **P2** |
| M7 | `topic_data` computation duplication (29 files) | 29 files | Low | Minor drift risk | **P2** |
| M8 | Builder default magic strings (19 files) | 19 files | Low | Inconsistency | **P2** |
| M9 | L1 fee JSON path duplication (22 files) | 22 files | Low | Path typo risk | **P2** |
| C1 | Missing `cluster_by` (240 models) | 240 files | Low | Query performance | **P2** |
| C2 | Missing `tags` (344 models) | 344 files | Low | Operational friction | **P2** |
| C3 | Missing `on_schema_change` (348 models) | 348 files | Low | Schema drift | **P2** |
| C4 | Missing schema.yml for unified models | 4 models | Low | No tests/docs | **P2** |
| C5 | Goldsky source naming (`PROD_LANDING`) | ~10 sources | Low | Confusion | **P3** |
| L1 | Phantom column removal comments (verbose) | 11 files | Trivial | Clutter | **P3** |
| L2 | Gwei-to-Wei inline `* 1e9` | 7 files | Trivial | Minor | **P3** |

---

## Prioritized Remediation Order

| Phase | PR | Title | Effort | Dependencies | Blocks |
|-------|------|-------|--------|-------------|--------|
| 1 | `01` | Fix build-blocking override column references | S | None | 09 | ✅ COMPLETED (PR #3397) |
| 2 | `02` | Create utility macros | M | None | 03, 04, 05, 06 | 📋 PENDING |
| 3 | `03` | Gold Events template macro + migration | M | 02 | None | 📋 PENDING |
| 3 | `04` | Gold Transactions template macro + migration | M | 02 | None | 📋 PENDING |
| 3 | `05` | Gold Blocks template macro + migration | L | 02 | None | 📋 PENDING |
| 3 | `06` | Gold Traces template macro + migration | M | 02 | None | 📋 PENDING |
| 4 | `07` | Extract row hash computation macro | L | None | None | 📋 PENDING |
| 5 | `08` | Add cluster_by, tags, on_schema_change | L | 03-06 (ideal) | None | 📋 PENDING |
| 5 | `09` | Schema.yml for unified + comment cleanup | S | 01 | None | 🔧 IN PROGRESS (stale comments remain in 19 files) |

---

## Dependency Matrix

```
Phase 1:  [01 Fix Override Refs] ──────────────────────────────────────> [09 Schema/Cleanup]
Phase 2:  [02 Utility Macros] ──┬──> [03 Gold Events]
                                ├──> [04 Gold Txns]     (parallel)
                                ├──> [05 Gold Blocks]
                                └──> [06 Gold Traces]
Phase 4:  [07 Row Hash Macro] (independent, anytime)
Phase 5:  [08 Config Properties] (ideally after 03-06 to avoid merge conflicts)
```

### Parallelism

- **Can run in parallel:** PRs 03, 04, 05, 06 (disjoint file sets - each touches only its asset type)
- **Can run in parallel:** PR 07 (independent - touches Bronze layer only)
- **Can run in parallel:** PR 01 and PR 02 (disjoint files)
- **Must be sequential:** PR 08 after PRs 03-06 (same files modified)
- **Must be sequential:** PR 09 after PR 01 (needs final column list)

---

## Files by PR Assignment

| PR | Files Modified | Files Created |
|----|---------------|--------------|
| 01 | `fact_evm_events.sql`, `fact_evm_decoded_events.sql` | None |
| 02 | None | 5 new macros in `nextgen_dbt/macros/` |
| 03 | 22 gold event files | 1 macro |
| 04 | 22 gold transaction files | 1 macro |
| 05 | 20 gold block files | 1 macro |
| 06 | 17 gold trace files | 1 macro |
| 07 | ~88 bronze files | 1 macro |
| 08 | ~348 model files | None |
| 09 | 20 raw files, `fact_evm_events.sql` | 1 schema.yml |

---

## Known Acceptable Deviations (NOT Debt)

These patterns were investigated and confirmed as intentional:

1. **Goldsky enrichment columns NULL when parent txn hasn't arrived** — LEFT JOIN by design; hash-based change detection picks up update later
2. **Linea receipts join scans full table** — receipts parquet has no timestamp/block_number for partition pruning
3. **Gold transactions are "slim" (24 cols)** — intentional; no vm_type/source_system/updated_at
4. **Provider NULL patterns** — Goldsky lacks `origin_function_signature`/`tx_succeeded` by design; documented with warnings
5. **Hex conversion macro (344 calls)** — already properly abstracted as `goldsky_hex_to_number()`
6. **View materialization for genesis/L1 data** — intentional for small reference datasets
