# NextGen Hardening — Tech Debt Inventory

**Session:** `nextgen-hardening-feb24`
**Date:** 2026-02-24
**Scope:** `nextgen_dbt/` (all models, macros, configs, tests)

---

## Executive Summary

A full scan of the nextgen_dbt codebase identified **21 distinct tech debt items** across 7 categories. The most impactful issues are:

1. **Orphaned chains** — plume and worldchain have models but no `dbt_project.yml` entry
2. **Massive bronze code duplication** — `chain_assignment` CTE (80+ files), row hashing (76+ files), topic parsing (16+ files) all copy-pasted
3. **Weak test coverage** — 247 models define `unique_key` with no unique test, 0 source freshness checks across 34 sources
4. **Hardcoded production references** — 3 files use `PC_DBT_DB.PROD.*` instead of `{{ ref() }}` / `{{ source() }}`
5. **RAW layer materialization** — 13+ chains use incremental instead of view, violating the stateless pass-through principle

The remediation is split into **8 PRs**, ordered by dependency and risk. Phases 1-4 are infrastructure and DRY improvements; Phases 5-8 are quality, observability, and cleanup.

---

## What's in GOOD Shape

Before the debt — areas the scan found clean:

| Area | Score | Notes |
|------|-------|-------|
| Gold layer macro adoption | 98% | 98 of ~100 gold models use `gold_columns()` |
| File naming convention | 100% | Every model follows `<layer>_<chain>_<type>.sql` |
| Jinja formatting | 100% | Consistent `{{ ref() }}` spacing everywhere |
| CTE naming | 100% | All chains use `raw_*`, `chain_assignment`, `converted_*` patterns |
| Config block structure | 100% | Uniform across all 185+ models |
| Macro utilization | 100% | All 28 macros are actively used, zero dead macros |
| dbt_project.yml vars | Clean | All vars active and documented |

---

## Severity Scoring

| ID | Issue | Blast Radius | Complexity | Risk | Priority |
|----|-------|-------------|-----------|------|----------|
| TD-01 | Missing dbt_project.yml entries (plume, worldchain) | High (chains orphaned) | Low | Low | **P0** |
| TD-02 | Missing source definitions (kaia, worldchain) | High (lineage broken) | Low | Low | **P0** |
| TD-03 | Hardcoded `PC_DBT_DB.PROD.*` references (3 files) | High (lineage broken) | Low | Medium | **P0** |
| TD-04 | Zero source freshness checks (34 sources) | High (stale data) | Low | Low | **P1** |
| TD-05 | `unique_key` without `unique` test (~247 models) | High (silent dupes) | Low | Low | **P1** |
| TD-06 | RAW layer as incremental (13+ chains) | Medium (unnecessary state) | Low | Medium | **P1** |
| TD-07 | Core EVM + observability models disabled | High (blocked features) | High | High | **P1** |
| TD-08 | `chain_assignment` CTE duplicated (80+ files) | Low (maintenance) | Medium | Low | **P1** |
| TD-09 | Row hashing duplicated (76+ files) | Low (maintenance) | Medium | Medium | **P1** |
| TD-10 | Goldsky topic parsing duplicated (16 files) | Low (maintenance) | Medium | Low | **P2** |
| TD-11 | Silver enrichment pattern duplicated (85 files) | Low (maintenance) | High | Medium | **P2** |
| TD-12 | Pricing logic divergence (native vs token transfers) | Medium (drift) | High | High | **P2** |
| TD-13 | Optimism warehouse config (30 files) | Medium (cost) | Low | Medium | **P2** |
| TD-14 | Missing `compare_to_legacy` tests (9 chains) | Medium (quality gap) | Low | Low | **P2** |
| TD-15 | Nested YAML config (price_data section) | Low (config clarity) | Low | Low | **P2** |
| TD-16 | Large files (11 files >300 lines) | Low (readability) | Medium | Low | **P3** |
| TD-17 | Actionable TODO/FIXME comments (7) | Low (tech debt markers) | Low | Low | **P3** |
| TD-18 | Commented-out code blocks (2 files) | Low (dead code) | Low | Low | **P3** |
| TD-19 | Disabled silver models undocumented (~100 models) | Low (onboarding) | Low | Low | **P3** |
| TD-20 | Dune uppercase refs undocumented (9 files) | Low (consistency) | Low | Low | **P3** |
| TD-21 | Hash filter NOT IN vs NOT EXISTS | Low (perf at scale) | High | Medium | **P3** |

---

## Prioritized Remediation Order

> **Status as of 2026-03-16**: ~30% complete. Phases 1 (partial) and 7 (mostly) are done. Phases 2-6 and 8 are pending.

| Phase | PR | Items Addressed | Risk | Effort | Status |
|-------|-----|----------------|------|--------|--------|
| 1 | Config fixes + hardcoded ref migration | TD-01, TD-02, TD-03, TD-15 | Low | Small | 🔧 IN PROGRESS (TD-01 done, TD-03 still has 2 hardcoded refs) |
| 2 | Create `chain_assignment` macro | TD-08 | Low | Medium | 📋 PENDING |
| 3 | Create row hash macros | TD-09 | Medium | Medium | 📋 PENDING |
| 4 | Create provider-specific topic/gas macros | TD-10 | Low | Medium | 📋 PENDING |
| 5 | RAW layer + Optimism config standardization | TD-06, TD-13 | Medium | Medium | 📋 PENDING |
| 6 | Source freshness + unique key tests | TD-04, TD-05 | Low | Medium | 📋 PENDING (0 source freshness checks, unique tests minimal) |
| 7 | Chain test expansion | TD-14 | Low | Medium | ✅ COMPLETED (compare_to_legacy tests across 27 chains) |
| 8 | Pricing consolidation + cleanup | TD-12, TD-17, TD-18, TD-19 | High | Large | 📋 PENDING |

---

## Dependency Matrix

```
Phase 1 (config fixes)
  └──> Phase 2 (chain_assignment macro) - touches same bronze files
        └──> Phase 3 (row hash macros) - touches same bronze files
              └──> Phase 4 (topic/gas macros) - touches same bronze files
                    └──> Phase 5 (RAW layer + Optimism config) - touches same chain files

Phase 6 (freshness + unique tests)  ──── independent, parallel-safe with 1-5
Phase 7 (chain test expansion)      ──── independent, parallel-safe with 1-5

Phase 8 (pricing + cleanup) ──── requires Phase 1 complete (chain config fixes)
```

**Phases 2 -> 3 -> 4 -> 5 must be sequential** (they all modify bronze/raw model files and would cause merge conflicts if run in parallel).

**Phases 6, 7 can run in parallel with each other and with Phases 1-5** (they only touch schema.yml and source.yml files, not model SQL).

**Phase 8 should run last** (high risk, modifies core business logic).

---

## Detailed Inventory by Category

### A. Configuration Issues

#### TD-01: Missing dbt_project.yml Entries (plume, worldchain)
- **Scope:** `dbt_project.yml` — no entry in `evm_chains` var
- **Problem:** Models exist at `models/chains/evm/plume/goldsky/` and `models/chains/evm/worldchain/goldsky/` but are invisible to `dbt run`
- **Impact:** Chains completely excluded from production builds
- **Fix:** Add entries to `evm_chains` with `enabled: true` and proper materialization config

#### TD-02: Missing Source Definitions (kaia, worldchain)
- **Scope:** No `*_sources.yml` files
- **Problem:** Kaia and Worldchain lack source YAML files despite having raw models
- **Impact:** Broken lineage tracking, no source metadata
- **Fix:** Create `kaia_sources.yml` and `worldchain_sources.yml`

#### TD-03: Hardcoded `PC_DBT_DB.PROD.*` References
- **Files:**
  - `models/core/evm/fact_evm_decoded_events.sql:174` — `INNER JOIN PC_DBT_DB.PROD.dim_events_silver`
  - `models/chains/evm/celo/goldsky/raw/raw_celo_epoch_reward_events.sql:41` — `PC_DBT_DB.PROD.HEX_TO_INT()` UDF
  - `models/equities/narratives/all/fact_equities_narratives.sql:147` — `PC_DBT_DB.PROD.CLAUDE_COMPLETE()` (commented out)
- **Impact:** Breaks dbt lineage graph, creates hidden production dependency
- **Fix:** Replace with `{{ ref() }}`, `{{ source() }}`, or native SQL equivalents

#### TD-15: Nested YAML Config (price_data)
- **File:** `dbt_project.yml:562-570`
- **Problem:** `gold:` nested under `massive:` instead of being a sibling key
- **Impact:** Config inheritance may be unclear
- **Fix:** Flatten to `price_data: {massive: {...}, gold: {...}}`

### B. Code Duplication

#### TD-08: Chain Assignment CTE (80+ copies)
- **Pattern:** 7-line CTE in every bronze model selecting from `gold_chains_metadata` with hardcoded chain name
- **Files:** All `bronze_*.sql` files across all chains
- **Fix:** Create `build_chain_assignment_cte(chain_name)` macro

#### TD-09: Row Hashing (76+ copies)
- **Pattern:** `md5(concat_ws('|', coalesce(field::varchar, ''), ...))` repeated per fact type with slight column variations
- **Files:** All bronze models
- **Fix:** Create `build_source_row_hash(fact_type, alias)` macro family (events, transactions, blocks, traces)

#### TD-10: Goldsky Topic Parsing (16 copies)
- **Pattern:** `SPLIT(topics, ',')` + `split_part` + `topic_data` concat — 15+ lines of complex inline logic
- **Files:** All Goldsky bronze event models (Ink, Plasma, Celo, Abstract, etc.)
- **Fix:** Create `parse_goldsky_topics(alias)` macro

#### TD-11: Silver Enrichment Pattern (85 copies)
- **Pattern:** Bronze events LEFT JOIN bronze transactions for `origin_function_signature`, `tx_succeeded`, `tx_from_address`, `tx_to_address`
- **Files:** All silver event models
- **Fix:** Defer — silver layer is systematically disabled and may be removed entirely

#### TD-12: Pricing Logic Divergence
- **Files:** `fact_evm_native_transfers.sql:226`, `fact_evm_token_transfers.sql`
- **Problem:** Both implement pricing joins via coingecko_id with divergent patterns
- **Fix:** Consolidate into shared CTE or macro. High risk — requires careful validation

### C. Materialization & Warehouse Issues

#### TD-06: RAW Layer as Incremental (13+ chains)
- **Scope:** 13+ chains use `+materialized: incremental` for RAW layer
- **Problem:** RAW should be stateless views (type casting + pass-through only)
- **Impact:** Unnecessary Snowflake state management, higher storage costs
- **Fix:** Change RAW materialization to `view` in dbt_project.yml

#### TD-13: Optimism Warehouse Config (30 files)
- **Files:** `models/chains/evm/optimism/flipside/`
- **Problem:** Uses `NEXT_GEN_XL` for both incremental and full-refresh (defeats dynamic sizing)
- **Impact:** Resource allocation waste — all runs use XL regardless of workload
- **Fix:** Rename to `NEXTGEN_OPTIMISM_SMALL` / `NEXTGEN_OPTIMISM_XL` pattern

### D. Test Coverage Gaps

#### TD-04: Zero Source Freshness Checks (34 sources)
- **Scope:** All 34 source YAML files
- **Impact:** No automated detection of stale upstream data
- **Fix:** Add `loaded_at_field` and `freshness` configs

#### TD-05: `unique_key` Without `unique` Test (~247 models)
- **Scope:** 354 models define unique_key, only ~107 have corresponding tests
- **Impact:** Silent duplicate rows accumulate without detection
- **Fix:** Add `unique_combination_of_columns` tests for all models with composite keys

#### TD-14: Missing `compare_to_legacy` Tests (9 chains)
- **Chains:** Sei, Kaia, Monad, Celo, Linea, HyperEVM, Plume, Tempo, Soneium
- **Impact:** No validation that nextgen output matches legacy production
- **Fix:** Add compare_to_legacy test entries in gold schema.yml

### E. Blocked Features

#### TD-07: Core EVM + Observability Disabled
- **Scope:** `core.evm` and `observability` model groups
- **Problem:** Blocked by override column migration (P0)
- **Impact:** Unified `fact_evm_*` tables not materializing
- **Note:** Not addressed in this remediation — requires separate override column work

### F. Dead Code & Documentation

#### TD-17: Actionable TODO Comments (7)
- Pricing consolidation, dim_chains test fix, event registry post-hook, coingecko hardcoded CASE, hash filter NOT EXISTS
- **Fix:** Address inline or convert to tracked issues

#### TD-18: Commented-Out Code Blocks (2 files)
- `fact_equities_narratives.sql:145-191` — LLM summary generation (145 lines)
- `raw_coingecko_metrics_snapshots.sql:102-137` — Debug query (38 lines)
- **Fix:** Remove or extract to documentation

#### TD-19: Disabled Silver Models Undocumented (~100 models)
- **Pattern:** `config(enabled=false)` + `select null as deprecated` with no explanation
- **Fix:** Add deprecation header comment explaining Bronze→Gold direct flow

#### TD-20: Dune Uppercase Refs Undocumented (9 files)
- **Chains:** Kaia, Monad, Sei (Dune provider)
- **Fix:** Add comment explaining source system naming convention

### G. Performance

#### TD-21: Hash Filter NOT IN vs NOT EXISTS
- **File:** `macros/incremental/build_hash_based_filter.sql`
- **Problem:** Uses `NOT IN` (tuple comparison); `NOT EXISTS` preferable at scale
- **Prerequisite:** TD-09 (row hash macros) to reduce blast radius
- **Priority:** P3 — defer until 4-day windows exceed ~100M rows

---

## Plan Documents

| Phase | Document | Description |
|-------|----------|-------------|
| 1 | [01_config-fixes-and-hardcoded-refs.md](./01_config-fixes-and-hardcoded-refs.md) | Add missing chains, sources, fix YAML nesting, replace hardcoded refs |
| 2 | [02_chain-assignment-macro.md](./02_chain-assignment-macro.md) | Extract chain_assignment CTE into reusable macro |
| 3 | [03_row-hash-macros.md](./03_row-hash-macros.md) | Extract row hashing into per-type macros |
| 4 | [04_provider-topic-gas-macros.md](./04_provider-topic-gas-macros.md) | Extract Goldsky topic parsing and Flipside gas conversion |
| 5 | [05_raw-layer-and-optimism-config.md](./05_raw-layer-and-optimism-config.md) | Standardize RAW materialization and Optimism warehouse naming |
| 6 | [06_source-freshness-and-unique-tests.md](./06_source-freshness-and-unique-tests.md) | Add freshness monitoring and uniqueness tests |
| 7 | [07_chain-test-expansion.md](./07_chain-test-expansion.md) | Add compare_to_legacy tests for remaining chains |
| 8 | [08_pricing-consolidation-and-cleanup.md](./08_pricing-consolidation-and-cleanup.md) | Consolidate pricing logic, remove dead code, document disabled models |
