# NextGen Hardening — Tech Debt Inventory

**Session:** `nextgen-hardening`
**Date:** 2026-02-10
**Scope:** `nextgen_dbt/` (all models, macros, configs, tests)

---

## Executive Summary

A full scan of the nextgen_dbt codebase identified **19 distinct tech debt items** across 6 categories. The most impactful issues are:

1. **Configuration bugs** in `dbt_project.yml` (duplicate Optimism entry, missing Tempo chain)
2. **Massive code duplication** in bronze models (~50+ files with copy-pasted CTEs)
3. **Weak test coverage** (24% of models undocumented, 0 FK tests, 0 source freshness checks)
4. **Inconsistent warehouse config** for Optimism (30 files using non-standard naming)

The remediation is split into **8 PRs**, ordered by dependency and risk. Phases 1-4 are infrastructure cleanup; Phases 5-8 are quality/observability improvements.

---

## Severity Scoring

| ID | Issue | Blast Radius | Complexity | Risk | Priority |
|----|-------|-------------|-----------|------|----------|
| TD-01 | ✅ COMPLETED — Duplicate Optimism in evm_chains config | High (union tables) | Low | Low | **P0** |
| TD-02 | ✅ COMPLETED — Missing Tempo in evm_chains config | High (chain excluded) | Low | Low | **P0** |
| TD-03 | Optimism raw layer materialized as incremental | Medium | Low | Low | **P0** |
| TD-04 | 2 unused macros (set_query_tag, set_warehouse_for_run) | Low | Low | Low | **P1** |
| TD-05 | Chain assignment CTE duplicated 50+ times | Low (maintenance) | Medium | Low | **P1** |
| TD-06 | Row hashing duplicated 20+ times | Low (maintenance) | Medium | Medium | **P1** |
| TD-07 | Optimism uses NEXT_GEN_XL warehouse (30 files) | Medium (cost) | Low | Medium | **P1** |
| TD-08 | Optimism dynamic_warehouse_prehook defeated | Medium (perf) | Low | Medium | **P1** |
| TD-09 | 10 core EVM models have no schema/tests | High (data quality) | Medium | Low | **P2** |
| TD-10 | 20+ models have unique_key but no unique test | High (silent dupes) | Low | Low | **P2** |
| TD-11 | 18 Goldsky silver models have zero tests | Medium | Low | Low | **P2** |
| TD-12 | compare_to_legacy tests exist for 13+ chains; remaining: BSC, Optimism, Avalanche, Celo, Monad, Tempo, Linea, Soneium | Medium | Low | Low | **P2** |
| TD-13 | 0 source freshness checks across 71 YAML files | High (stale data) | Low | Low | **P2** |
| TD-14 | 0 foreign key relationship tests | Medium | Medium | Low | **P3** |
| TD-15 | Pricing logic duplicated in native/token transfers | Medium (drift) | High | High | **P3** |
| TD-16 | Kaia uses uppercase date_column parameters | Low | Low | Low | **P3** |
| TD-17 | Only 4 models have tags | Low | Low | Low | **P3** |
| TD-18 | 31 disabled silver models lack deprecation docs | Low | Low | Low | **P3** |
| TD-19 | Settlement chain_id test commented out (dbt_utils limitation) | Low | High | Low | **P3** |
| TD-20 | Hash filter uses NOT IN instead of NOT EXISTS (perf) | Low | High | Medium | **P3** |

---

## Prioritized Remediation Order

| Phase | PR | Items Addressed | Risk | Effort | Parallel-Safe With |
|-------|-----|----------------|------|--------|-------------------|
| 1 | Fix dbt_project.yml + remove unused macros | TD-01, TD-02, TD-03, TD-04 | Low | Small | Phase 5, 6, 7 |
| 2 | Create chain_assignment_cte macro | TD-05 | Low | Medium | Phase 5, 6, 7 |
| 3 | Create row_hash macros | TD-06 | Medium | Medium | Phase 5, 6, 7 |
| 4 | Standardize Optimism config | TD-07, TD-08 | Medium | Medium | Phase 5, 6, 7 |
| 5 | Add core EVM schema docs + tests | TD-09, TD-10 | Low | Medium | Phase 1, 2, 3, 4 |
| 6 | Expand chain test coverage | TD-11, TD-12 | Low | Medium | Phase 1, 2, 3, 4 |
| 7 | Add source freshness monitoring | TD-13 | Low | Small | Phase 1, 2, 3, 4 |
| 8 | Consolidate pricing logic | TD-15 | High | Large | Must follow Phase 1 |

---

## Dependency Matrix

```
Phase 1 (config fixes)
  └──▶ Phase 2 (chain assignment macro) - touches same bronze files
        └──▶ Phase 3 (row hash macros) - touches same bronze files
              └──▶ Phase 4 (Optimism config) - touches Optimism bronze files

Phase 5 (core EVM tests) ──── independent, parallel-safe with 1-4
Phase 6 (chain tests)    ──── independent, parallel-safe with 1-4
Phase 7 (freshness)      ──── independent, parallel-safe with 1-4

Phase 8 (pricing consolidation) ──── requires Phase 1 complete (Tempo chain config)
```

**Phases 2→3→4 must be sequential** (they all modify bronze model files and would cause merge conflicts if run in parallel).

**Phases 5, 6, 7 can run in parallel with each other and with Phases 1-4** (they only touch schema.yml and source.yml files, not model SQL).

**Phase 8 should run last** (high risk, modifies core business logic).

---

## Detailed Inventory by Category

### A. Configuration Issues

#### TD-01: Duplicate Optimism Entry in evm_chains — ✅ COMPLETED
- **File:** `dbt_project.yml:359-365`
- **Problem:** Two entries for `optimism` in `evm_chains` var. Second lacks `enabled: true`.
- **Impact:** Depending on YAML parsing, may cause duplicate UNION ALL or unpredictable behavior.
- **Fix:** Delete lines 363-365.
- **Resolution:** Only one entry exists in current `dbt_project.yml`.

#### TD-02: Missing Tempo Chain in evm_chains — ✅ COMPLETED
- **File:** `dbt_project.yml` (absent from lines 326-365)
- **Problem:** `models/chains/evm/tempo/goldsky/` has 14 SQL models but Tempo is not in the `evm_chains` config.
- **Impact:** Tempo data is NOT included in unified EVM fact tables (`fact_evm_blocks`, etc.)
- **Fix:** Add Tempo entry to `evm_chains`.
- **Resolution:** Tempo now exists in `evm_chains` with `enabled: true` and materialization config.

#### TD-03: Optimism Raw Layer as Incremental
- **File:** `dbt_project.yml:204`
- **Problem:** Optimism raw layer uses `+materialized: incremental` while all other chains use `view`.
- **Impact:** Inconsistent pattern; raw layer should be a view (or table) for passthrough.
- **Fix:** Change to `+materialized: view` to match other chains.

#### TD-07: Optimism Non-Standard Warehouse Naming
- **Files:** 30 files in `models/chains/evm/optimism/flipside/`
- **Problem:** Uses `NEXT_GEN_XL` instead of `NEXTGEN_OPTIMISM_SMALL`/`NEXTGEN_OPTIMISM_XL`.
- **Impact:** Resource allocation inconsistency; all models run on XL regardless of workload.

#### TD-08: Optimism Dynamic Warehouse Prehook Defeated
- **Files:** Multiple Optimism bronze/gold models
- **Problem:** `pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')]` passes the same warehouse for both args, defeating the dynamic sizing purpose.
- **Impact:** Full refreshes and incremental runs both use XL—no cost savings on incremental.

### B. Code Duplication

#### TD-05: Chain Assignment CTE (50+ copies)
- **Pattern:** 7-line CTE in every bronze model selecting from `gold_chains_metadata` with hardcoded chain name.
- **Example locations:** Every `bronze_*.sql` file across all chains.
- **Fix:** Create `build_chain_assignment_cte(chain_name)` macro.

#### TD-06: Row Hashing (20+ copies)
- **Pattern:** `md5(concat_ws('|', coalesce(field::varchar, ''), ...))` repeated per fact type with slight column variations.
- **Example locations:** All bronze models.
- **Fix:** Create `build_source_row_hash(fields)` macro.

#### TD-15: Pricing Logic Duplication
- **Files:** `fact_evm_native_transfers.sql:226`, `fact_evm_token_transfers.sql`
- **Problem:** Both models implement pricing joins via coingecko_id but with divergent patterns.
- **Fix:** Consolidate into shared CTE or macro. High risk—requires careful validation.

### C. Dead Code

#### TD-04: Unused Macros
- **`macros/set_query_tag.sql`** — Zero references outside its own definition.
- **`macros/helpers/set_warehouse_for_run.sql`** — Zero references outside its own definition. Superseded by `dynamic_warehouse_prehook`.

### D. Test Coverage Gaps

#### TD-09: Core EVM Models Undocumented
- **Models without schema.yml:** `fact_evm_blocks`, `fact_evm_events`, `fact_evm_traces`, `fact_evm_transactions`, `fact_evm_transfers`, `fact_evm_classified_token_transfers`, `fact_evm_standardized_token_transfers`, `fact_evm_address_credits`, `fact_evm_address_debits`, `agg_evm_address_balances`
- **Impact:** No column documentation, no tests.

#### TD-10: unique_key Without unique Test
- **Scope:** 20+ models define `unique_key` in config but have no corresponding `unique` or `not_null` test.
- **Impact:** Silent duplicate rows can accumulate without detection.

#### TD-11: Goldsky Silver Models Untested
- **Chains affected:** Abstract, Plasma, Tempo, Worldchain, HyperEVM (18 models total)
- **Impact:** No quality gates between bronze and gold layers.

#### TD-12: Missing Legacy Comparison Tests — Partially Resolved
- `compare_to_legacy` tests now exist for **13+ chains**: Ethereum, Kaia, Abstract, Berachain, HyperEVM, Gnosis, Ink, Story, Unichain, Plasma, Worldchain, Sei, Polygon.
- **Remaining chains without `compare_to_legacy`:** BSC, Optimism, Avalanche, Celo, Monad, Tempo, Linea, Soneium.

#### TD-13: Zero Source Freshness Checks
- **Scope:** All source YAML files (71 files)
- **Impact:** No automated detection of stale upstream data.

#### TD-14: Zero FK Relationship Tests
- **Scope:** Entire codebase.
- **Impact:** No validation that foreign keys reference valid dimension records.

### E. Naming & Style Inconsistencies

#### TD-16: Kaia Uppercase Date Column Parameters
- **Files:** `bronze_kaia_events.sql`, `raw_kaia_blocks.sql`, etc.
- **Problem:** Uses `BLOCK_DATE` and `DATE` instead of lowercase `block_timestamp`.
- **Impact:** Cosmetic; functionally correct but breaks naming convention.

#### TD-17: Missing Tags
- **Scope:** 140+ models lack tags; only 4 unified fact tables have `evm_facts` tag.
- **Impact:** Limited ability to select model groups via `dbt run -s tag:`.

#### TD-18: Inconsistent Silver Deprecation Documentation
- **Scope:** 31 disabled silver models, only Optimism has deprecation comments.
- **Impact:** New developers can't easily understand why silver is skipped.

### F. Performance Optimization

#### TD-20: Migrate Hash Filter from NOT IN to NOT EXISTS
- **File:** `macros/incremental/build_hash_based_filter.sql`
- **Problem:** The hash-based incremental filter uses `NOT IN` (tuple comparison). `NOT EXISTS` would be preferable for Snowflake's optimizer (cleaner anti-join semantics, potentially smaller build-side footprint in the hash anti-join). An earlier attempt (PR #2844, 2026-01-21) to switch to `NOT EXISTS` introduced a column resolution bug—unqualified column names in the correlated subquery resolved to the subquery's own table instead of the outer query, silently filtering out all rows. Reverted in PR #3142.
- **Impact:** Low at current scale. Ethereum traces peaks at ~59M rows in the 4-day window; `NOT IN` handles this fine. Would matter at ~100M+ rows where build-side materialization could cause spilling.
- **Fix:** Requires renaming the `source_row_hash` SELECT alias in all 214+ models to a unique name (e.g., `_src_row_hash`) that doesn't collide with the target table's column, plus adding a `source_alias` parameter to the macro for qualifying unique key columns. Batched refactor across all models.
- **Prerequisite:** TD-06 (row hash macros) would reduce blast radius—extract hash computation into a macro first, then rename the alias in one place.
- **Priority:** **P3** — defer until 4-day window sizes grow past ~100M rows or TD-06 is completed.

### G. Known Limitations

#### TD-19: Settlement Chain ID Test Disabled
- **File:** `models/dimensions/chains/gold/tests.yml:28`
- **Problem:** `expression_is_true` test doesn't support nested `{{ this }}` references.
- **Impact:** Test is commented out; no validation of settlement chain relationships.
- **Note:** This is a dbt_utils limitation, not a codebase issue. Requires a custom test macro.

---

## Plan Documents

| Phase | Document | Description |
|-------|----------|-------------|
| 1 | [01_fix-dbt-project-config.md](./01_fix-dbt-project-config.md) | Fix config bugs, remove dead macros |
| 2 | [02_create-chain-assignment-macro.md](./02_create-chain-assignment-macro.md) | Extract chain assignment CTE into macro |
| 3 | [03_create-row-hash-macros.md](./03_create-row-hash-macros.md) | Extract row hashing into macros |
| 4 | [04_standardize-optimism-config.md](./04_standardize-optimism-config.md) | Standardize Optimism warehouse naming |
| 5 | [05_add-core-evm-schema-tests.md](./05_add-core-evm-schema-tests.md) | Document and test core EVM fact tables |
| 6 | [06_expand-chain-test-coverage.md](./06_expand-chain-test-coverage.md) | Expand test coverage across chains |
| 7 | [07_add-source-freshness-monitoring.md](./07_add-source-freshness-monitoring.md) | Add freshness checks to sources |
| 8 | [08_consolidate-pricing-logic.md](./08_consolidate-pricing-logic.md) | Consolidate pricing join patterns |
