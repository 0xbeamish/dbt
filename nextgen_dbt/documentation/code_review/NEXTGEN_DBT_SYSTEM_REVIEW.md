# NextGen DBT System Review

> **Historical snapshot from 2026-01-17.** Some findings have been addressed -- see inline status updates. The project has since expanded from 3 to 22 EVM chains across 3 providers.

**Date:** 2026-01-17
**Reviewer:** Claude (Staff Analytics Engineer)
**Scope:** `/nextgen_dbt/` - Full dbt + Data Engineering Review

---

## Executive Summary

This is a **well-architected blockchain analytics system** with sophisticated incremental strategies, clean medallion layers, and config-driven extensibility. The recent refactoring (incremental gold layers, silver stub pattern) significantly improves the architecture.

**Overall Grade: B+**

The system is production-ready with solid foundations. Key areas for improvement are test coverage, source freshness, and hash filter performance at scale.

---

## Current Architecture Summary

### Data Flow

```
sources → raw_ → bronze_ → [silver_] → gold_ → fact_evm_* (unified) → core/evm/* (transformations)
```

**Note:** Silver layer is now active for all chains. While Flipside and Dune provide tx addresses in RAW (so Silver does minimal enrichment), Silver models exist and run for all 22 chains to maintain pipeline consistency.

### Key Stats
- **107 SQL models**, **17 macros**
- **22 EVM chains** across 3 providers (Goldsky 12, Flipside 7, Dune 3) -- expanded from 3 at time of review
- **3-tier token transfer pipeline:** standardized → classified → enriched
- **Config-driven chain unification:** `dbt_project.yml` vars.evm_chains

### Recent Improvements (Addressed in This Review)
- ✅ Gold layers now incremental (not views)
- ✅ Silver layers properly stubbed when no enrichment needed
- ✅ Goldsky macro for hex conversion (`goldsky_hex_to_number`)
- ✅ Clean CTE pattern for pre-computing conversions

---

## 1. Architecture & Separation of Concerns

### What's Working Well

| Aspect | Details |
|--------|---------|
| **Medallion Architecture** | Clean layering: raw → bronze → silver → gold → unified → core |
| **Config-Driven Unification** | `vars.evm_chains` in `dbt_project.yml:217-226` enables no-SQL chain addition |
| **Chain-Vendor Isolation** | `chains/evm/{chain}/{vendor}/` properly isolates vendor-specific normalization |
| **Dimension Tables** | `gold_chains_metadata` as single source of truth for chain attributes |
| **Silver Optimization** | Conditional silver layer - active only when enrichment needed |
| **Gold Incremental** | Gold layers now properly incremental (not views) |

### Issues & Recommendations

#### P1: Hardcoded External Table Reference

**File:** `models/core/evm/fact_evm_decoded_events.sql:210`
```sql
inner join PC_DBT_DB.PROD.dim_events_silver ed
```

**Recommendation:** Add as dbt source or migrate into project:
```yaml
# models/dimensions/events/sources.yml
sources:
  - name: PC_DBT_DB
    database: PC_DBT_DB
    schema: PROD
    tables:
      - name: dim_events_silver
```

#### P2: Empty Placeholder Directories

**Locations:**
- `models/chains/{hypercore,movevm,svm}/`
- `models/core/{hypercore,movevm,svm}/`
- `models/outputs/evm/`

**Recommendation:** Remove empty directories or add README.md explaining future use.

#### ~~P3: Goldsky Macro Folder Structure~~ ✅ RESOLVED

**Status:** Fixed on 2026-01-17

**Previous:** `macros/goldsky/blocks/goldsky_hex_to_number.sql`
**Current:** `macros/goldsky/goldsky_hex_to_number.sql` (top-level in goldsky folder)

### Architecture Decision Record

The silver stub pattern is well-implemented. Key insight:

| Vendor | Silver Status | Reason |
|--------|---------------|--------|
| Flipside | Active (minimal enrichment) | tx addresses available in RAW; Silver active for pipeline consistency |
| Dune | Active (minimal enrichment) | tx addresses available in RAW; Silver active for pipeline consistency |
| Goldsky | **Active** (tx address join) | Must join transactions for tx addresses |

Silver is now active for all 22 chains to maintain pipeline consistency.

---

## 2. dbt Modeling Quality

### What's Working Well

| Aspect | Details |
|--------|---------|
| **Explicit Unique Keys** | All models define `unique_key` properly |
| **Stable Grain** | Clear grain at event/transaction/block level |
| **Surrogate Keys** | `artemis_chain_id` provides stable immutable identifier |
| **3-Tier Transfer Pipeline** | Isolates change frequency (standardized → classified → enriched) |
| **Goldsky Conversion Pattern** | `converted_blocks` CTE computes values once for reuse |

### Issues & Recommendations

#### ~~P1: Duplicate existing_chains CTEs~~ ✅ RESOLVED

**Status:** Fixed on 2026-01-17

Removed unused `existing_chains` CTEs from 5 core models:
- `models/core/evm/fact_evm_enriched_token_transfers.sql`
- `models/core/evm/fact_evm_classified_token_transfers.sql`
- `models/core/evm/fact_evm_standardized_token_transfers.sql`
- `models/core/evm/fact_evm_native_transfers.sql`
- `models/core/evm/fact_evm_transfers.sql`

Chain detection is now handled entirely at the macro level.

#### P2: Inconsistent Hash Column Naming

**Variations found:**
- `source_row_hash` (most models)
- `classified_source_row_hash` (classified_token_transfers.sql:172)
- `pre_enrichment_hash` (decoded_events.sql:204)

**Recommendation:** Standardize:
- `source_row_hash` for final hash
- `upstream_source_row_hash` for lineage preservation

#### ~~P2: Goldsky Transactions - Manual Hex Conversion~~ ✅ RESOLVED

**Status:** Fixed on 2026-01-17

**File:** `models/chains/evm/abstract/goldsky/bronze/bronze_abstract_transactions.sql`

Now uses `converted_transactions` CTE pattern with `goldsky_hex_to_number` macro:
```sql
converted_transactions as (
    select
        rt.*,
        {{ goldsky_hex_to_number('rt.value', default_value=0) }} as value_converted,
        {{ goldsky_hex_to_number('rt.receipt_gas_used', default_value=0) }} as gas_used_converted,
        -- ... all other conversions
    from raw_transactions rt
)
```

This ensures conversions are computed once and reused consistently in output columns and hash computation.

---

## 3. Incremental Strategy & Correctness

### What's Working Well

| Aspect | Details |
|--------|---------|
| **Chain-Aware Loading** | `build_evm_union_all_sql` auto-detects new chains |
| **Event-Aware Loading** | Registry prevents "time-bomb" for rare events |
| **Hash-Based Change Detection** | `source_row_hash` enables row-level change detection |
| **Predicate + CTE Consistency** | Predicates use `lookback_days + 1`, CTEs use exact `lookback_days` |
| **Registry Protection** | `full_refresh=var("allow_full_refresh_registries", false)` |

### Issues & Recommendations

#### ~~P0: Hash Filter Uses NOT IN (Correctness/Safety Risk)~~ ✅ RESOLVED

**Status:** Fixed on 2026-01-20

**File:** `macros/incremental/build_hash_based_filter.sql:74-80`

Changed from `NOT IN` to `NOT EXISTS` pattern:
```sql
not exists (
    select 1
    from {{ target_table }} _existing
    where _existing.unique_key = unique_key
      and _existing.hash = hash
      and _existing.date >= ...
)
```

**Why NOT EXISTS is preferred:**
1. **NULL Safety**: `NOT IN` with NULLs in subquery returns UNKNOWN (0 rows silently).
   `NOT EXISTS` handles NULLs correctly by design - defensive coding prevents silent failures.
2. **Industry Best Practice**: `NOT EXISTS` clearly expresses anti-join intent and is the
   standard pattern for "rows not matching" queries.
3. **Snowflake Compatibility**: Snowflake's decorrelation optimizer handles both patterns
   well (transforms correlated subqueries into efficient hash joins), so no performance penalty.

**Note:** Original concern was performance at scale. Research shows Snowflake's modern
optimizer handles both patterns efficiently. The stronger argument is NULL safety and
defensive coding practices.

#### P1: Registry Race Condition

**File:** `models/registries/int_evm_chain_event_registry.sql:72-73`
```sql
where ingested_at > (select coalesce(max(last_processed_at), '1900-01-01'::timestamp) from {{ this }})
```

Overlapping runs could process duplicate events.

**Recommendation:** Add idempotency check or use `MERGE` with `unique_key` instead of append pattern.

#### P1: Late-Arriving Data Strategy Undocumented

The 3-day lookback handles most late data, but no documented strategy for data arriving >3 days late.

**Recommendation:** Document in CLAUDE.md:
```markdown
## Late-Arriving Data Strategy
- Default lookback: 3 days
- Weekly backfill: `dbt run --vars '{"lookback_days": 30}'`
- Expected max lateness: 7 days (backfill if longer)
```

---

## 4. Performance & Cost Optimization

### What's Working Well

| Aspect | Details |
|--------|---------|
| **Incremental Predicates** | All models use `incremental_predicates` for 98%+ scan reduction |
| **Dynamic Warehouse** | `dynamic_warehouse_prehook` scales based on run type |
| **Clustering** | `cluster_by=["artemis_chain_id", "block_date"]` for cross-chain queries |
| **Shared CTE Pattern** | `transactions_filtered` CTE avoids duplicate scans |
| **Pre-Computed Conversions** | Goldsky `converted_blocks` CTE computes once, reuses everywhere |

### Issues & Recommendations

#### P1: Full Table Scans in Observability

**File:** `models/observability/tables/int_evm_fact_table_observations.sql:75-117`

UNIONs all four fact tables without date filter:
```sql
select ... from {{ ref('fact_evm_blocks') }}
union all
select ... from {{ ref('fact_evm_events') }}
```

**Recommendation:** Add date filter or use sampling:
```sql
select ... from {{ ref('fact_evm_blocks') }}
where block_date >= dateadd(day, -7, current_date())
```

#### ~~P2: Goldsky Transactions - Repeated Conversion Expressions~~ ✅ RESOLVED

**Status:** Fixed on 2026-01-17

**File:** `models/chains/evm/abstract/goldsky/bronze/bronze_abstract_transactions.sql`

Now uses `converted_transactions` CTE pattern (same as `bronze_abstract_blocks.sql`):
- All conversions computed once using `goldsky_hex_to_number` macro
- Pre-computed values reused in output columns and hash computation
- Ensures consistency between output and hash

---

## 5. Tests, Contracts, and Data Quality

### What's Working Well

| Aspect | Details |
|--------|---------|
| **SCD2 Integrity** | `gold_chains_metadata` has unique_combination_of_columns test |
| **Accepted Values** | Chain names validated against known list |
| **Expression Tests** | Zero-price percentage warning in enriched_token_transfers |

### Issues & Recommendations

#### P0: Missing Source Freshness Checks

**Impact:** Silent stale data causes incorrect downstream analytics.

**Recommendation:** Add to all sources:
```yaml
sources:
  - name: ETHEREUM_FLIPSIDE
    freshness:
      warn_after: {count: 6, period: hour}
      error_after: {count: 24, period: hour}
    loaded_at_field: block_timestamp
```

#### P0: Missing Primary Key Tests on Unified Tables

**Files affected:** `fact_evm_events`, `fact_evm_transactions`, `fact_evm_blocks`, `fact_evm_traces`

**Recommendation:** Create `models/chains/evm/all/schema.yml`:
```yaml
version: 2
models:
  - name: fact_evm_events
    columns:
      - name: transaction_hash
        tests: [not_null]
      - name: event_index
        tests: [not_null]
      - name: artemis_chain_id
        tests: [not_null]
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns: [transaction_hash, event_index, artemis_chain_id]
```

#### P0: No dbt Contracts Defined

**Recommendation:** Add to core output models:
```sql
{{ config(
    contract: { enforced: true },
    columns: [
        {"name": "transaction_hash", "data_type": "varchar"},
        {"name": "event_index", "data_type": "number"},
        ...
    ]
) }}
```

#### P1: Missing Blockchain-Specific Tests

No tests for:
- Block number continuity
- Transaction hash format (66 chars, 0x prefix)
- Duplicate event detection (reorgs)

**Recommendation:** Create custom tests:
```sql
-- tests/core/evm/test_block_continuity.sql
with gaps as (
    select chain, block_number,
           block_number - lag(block_number) over (partition by chain order by block_number) as gap
    from {{ ref('fact_evm_blocks') }}
)
select * from gaps where gap > 1
```

---

## 6. Observability & Operability

### What's Working Well

| Aspect | Details |
|--------|---------|
| **Observability Table** | `int_evm_fact_table_observations` tracks chain coverage |
| **Load Type Tracking** | `_dbt_load_type` column shows load classification |
| **Invocation Tracking** | `dbt_invocation_id` in decoded_events |
| **Registry Protection Tags** | `tags=["protect_from_full_refresh"]` |

### Issues & Recommendations

#### P1: No Meta Tables for Run Auditing

No model captures run times, row counts, or costs.

**Recommendation:** Create audit table:
```sql
-- models/observability/tables/dbt_run_audit.sql
{{ config(materialized='incremental', incremental_strategy='append') }}
select
    '{{ invocation_id }}' as invocation_id,
    '{{ model.name }}' as model_name,
    current_timestamp() as completed_at
```

#### P2: Model Selection Strategy Undocumented

**Recommendation:** Add to CLAUDE.md:
```markdown
## Model Selection Patterns
# Hourly: Core pipeline
dbt run --select tag:evm_facts+ --exclude tag:observability

# Daily: Full pipeline
dbt run --select +tag:evm_facts+

# Weekly: Backfill + observability
dbt run --vars '{"lookback_days": 30}' --select tag:observability
```

---

## 7. Extensibility for New Chains / Protocols

### What's Working Well

| Aspect | Details |
|--------|---------|
| **Config-Driven Addition** | Modify `dbt_project.yml` only for new chains |
| **Schema Alignment** | All gold tables output identical schemas |
| **Fact Type Configuration** | `fact_types` per chain allows chains without traces |
| **Silver Stub Pattern** | Clear decision path for when silver is needed |

### Issues & Recommendations

#### P1: Missing Onboarding Checklist

**Recommendation:** Create `documentation/ADDING_NEW_CHAIN.md`:

```markdown
# Adding a New EVM Chain

## Decision Tree: Is Silver Layer Needed?

1. Does the vendor provide `tx_from_address` and `tx_to_address` in event logs?
   - **YES (Flipside, Dune):** Skip silver, gold reads from bronze
   - **NO (Goldsky):** Silver joins events to transactions

## Steps

### 1. Add to Configuration
\`\`\`yaml
# dbt_project.yml
evm_chains:
  - name: "newchain"
    model_ref: "gold_newchain"
    fact_types: ["blocks", "events", "traces", "transactions"]
\`\`\`

### 2. Add Chain to Seed
Add row to `chains_seed.csv` with all required metadata.

### 3. Create Source Definition
\`\`\`
models/chains/evm/newchain/{vendor}/raw/{vendor}_sources.yml
\`\`\`

### 4. Create Models
Copy from similar vendor (Flipside→Flipside, Dune→Dune, Goldsky→Goldsky):
- raw_newchain_*.sql (4 files)
- bronze_newchain_*.sql (4 files)
- silver_newchain_*.sql (stubs or active per decision tree)
- gold_newchain_*.sql (4 files)

### 5. Test
\`\`\`bash
dbt run --select newchain --vars '{"test_mode": true}'
dbt test --select newchain
\`\`\`
```

#### P2: Goldsky Macro Could Be Expanded

**Current:** `goldsky_hex_to_number` for numeric conversion.

**Recommendation:** Add companion macros:
```sql
{% macro goldsky_hex_to_address(column) %}
-- Convert 32-byte hex to 20-byte address (strip leading zeros)
{% endmacro %}

{% macro goldsky_parse_topics(topics_string) %}
-- Split comma-separated topics into array
{% endmacro %}
```

---

## 8. Vestigial Code Cleanup

### Items to Remove

| Priority | Item | Location | Action |
|----------|------|----------|--------|
| ~~P1~~ | ~~Unused `existing_chains` CTEs~~ | ~~5 core models~~ | ✅ DONE |
| P2 | Empty directories | `models/chains/{hypercore,movevm,svm}/` etc. | Delete or add README |
| P2 | Commented test | `models/dimensions/chains/gold/tests.yml:24-31` | Fix or delete |
| P3 | Archive docs | `documentation/archive/` | Review and prune |

---

## 9. Prioritized Issue List

| Priority | Category | Issue | Location | Impact |
|----------|----------|-------|----------|--------|
| **P0** | Correctness | Missing source freshness checks | All source YAMLs | Silent stale data |
| **P0** | Correctness | No unique key tests on unified tables | `fact_evm_*` | Duplicates undetected |
| **P0** | Correctness | No dbt contracts | Core output models | Schema drift |
| ~~P0~~ | ~~Performance~~ | ~~`NOT IN` subquery in hash filter~~ | ~~`build_hash_based_filter.sql:74`~~ | ✅ RESOLVED |
| **P1** | Maintainability | Hardcoded external table | `fact_evm_decoded_events.sql:210` | Silent breakage |
| **P1** | Correctness | Registry race condition | `int_evm_chain_event_registry.sql:72` | Duplicates |
| ~~P1~~ | ~~Maintainability~~ | ~~Dead `existing_chains` CTEs~~ | ~~5 core models~~ | ✅ RESOLVED |
| **P1** | Operability | No run auditing | Project-wide | Debugging blind spots |
| **P1** | Extensibility | Missing onboarding checklist | Documentation | Slow chain addition |
| **P2** | Performance | Full scans in observability | `int_evm_fact_table_observations.sql` | High cost |
| **P2** | Style | Inconsistent hash naming | Multiple models | Confusion |
| ~~P2~~ | ~~Performance~~ | ~~Repeated conversions in Goldsky transactions~~ | ~~`bronze_abstract_transactions.sql`~~ | ✅ RESOLVED |
| **P3** | Style | Empty directories | Multiple locations | Clutter |
| ~~P3~~ | ~~Style~~ | ~~Goldsky macro subfolder~~ | ~~`macros/goldsky/blocks/`~~ | ✅ RESOLVED |

---

## 10. Next 2 Weeks Execution Plan

### Week 1: Critical Fixes (Safety)

| Day | Task | Files Affected |
|-----|------|----------------|
| 1 | Add source freshness to all sources | `*_sources.yml` (6 files) |
| 1 | Add unique key tests to unified tables | Create `models/chains/evm/all/schema.yml` |
| ~~2~~ | ~~Fix hash filter: `NOT IN` → `NOT EXISTS`~~ | ✅ DONE |
| ~~2~~ | ~~Remove dead `existing_chains` CTEs~~ | ✅ DONE |
| 3 | Add dbt source for PC_DBT_DB | Create `models/dimensions/events/sources.yml` |
| 3 | Run full test suite, fix failures | - |
| 4 | Document late-arriving data strategy | `CLAUDE.md` |
| 5 | Remove empty directories | Multiple locations |

### Week 2: Quality & Documentation

| Day | Task | Files Affected |
|-----|------|----------------|
| 1 | Add dbt contracts to core models | 5+ core output models |
| 2 | Create onboarding documentation | `documentation/ADDING_NEW_CHAIN.md` |
| 2 | Add blockchain-specific tests | Create `tests/core/evm/` |
| 3 | Document model selection patterns | `CLAUDE.md` |
| 3 | Create run auditing post-hook | `models/observability/` |
| ~~4~~ | ~~Refactor Goldsky transactions with CTE pattern~~ | ✅ DONE |
| ~~4~~ | ~~Move Goldsky macro to top-level~~ | ✅ DONE |
| 5 | Final review and CLAUDE.md update | - |

---

## Appendix A: Goldsky Macro Review

### `goldsky_hex_to_number` (macros/goldsky/goldsky_hex_to_number.sql)

**Assessment:** Well-implemented with clear documentation.

**Strengths:**
- Handles both hex (0x prefix) and decimal strings
- Configurable default value (`default_value=0` for non-nullable, `default_value=none` for nullable)
- Null-safe with trim handling

**Usage in Codebase (Updated 2026-01-17):**
- ✅ Used in `bronze_abstract_blocks.sql` (via `converted_blocks` CTE)
- ✅ Used in `bronze_abstract_transactions.sql` (via `converted_transactions` CTE)
- ⚪ N/A for `bronze_abstract_events.sql` (uses split_part for topics, not numeric conversion)

**Future Enhancements:** Consider adding companion macros for addresses and topic parsing.

---

## Appendix B: Architecture Diagram

```
┌─────────────────────────────────────────────────────────────────────────┐
│                           DATA SOURCES                                   │
├─────────────┬─────────────┬─────────────────────────────────────────────┤
│  Flipside   │    Dune     │               Goldsky                       │
│ (Ethereum)  │   (Kaia)    │             (Abstract)                      │
└──────┬──────┴──────┬──────┴────────────────┬────────────────────────────┘
       │             │                       │
       ▼             ▼                       ▼
┌─────────────────────────────────────────────────────────────────────────┐
│                              RAW LAYER                                   │
│   Views over sources with type enforcement                               │
└──────┬──────────────┬──────────────────────┬────────────────────────────┘
       │              │                      │
       ▼              ▼                      ▼
┌─────────────────────────────────────────────────────────────────────────┐
│                            BRONZE LAYER                                  │
│   Vendor normalization + chain enrichment + hash computation             │
│   └─ goldsky_hex_to_number macro for Goldsky                            │
└──────┬──────────────┬──────────────────────┬────────────────────────────┘
       │              │                      │
       │              │                      ▼
       │              │     ┌────────────────────────────────────────────┐
       │              │     │              SILVER LAYER                   │
       │              │     │   ACTIVE: Goldsky events (tx address join)  │
       │              │     └────────────────┬───────────────────────────┘
       │              │                      │
       ▼              ▼                      ▼
┌─────────────────────────────────────────────────────────────────────────┐
│                             GOLD LAYER                                   │
│   Chain-specific incremental tables (from Bronze or Silver)              │
│   └─ Silver stub (enabled=false) when no enrichment needed              │
└──────┬──────────────┬──────────────────────┬────────────────────────────┘
       │              │                      │
       └──────────────┼──────────────────────┘
                      │
                      ▼
┌─────────────────────────────────────────────────────────────────────────┐
│                           UNIFIED LAYER                                  │
│   fact_evm_* tables (UNION ALL via build_evm_union_all_sql macro)       │
│   └─ Config-driven: vars.evm_chains in dbt_project.yml                  │
└─────────────────────────────────────┬───────────────────────────────────┘
                                      │
                                      ▼
┌─────────────────────────────────────────────────────────────────────────┐
│                             CORE LAYER                                   │
│   Downstream transformations                                             │
│   ├─ fact_evm_decoded_events (UDF decoding)                             │
│   ├─ fact_evm_standardized_token_transfers (Tier 1)                     │
│   ├─ fact_evm_classified_token_transfers (Tier 2)                       │
│   ├─ fact_evm_enriched_token_transfers (Tier 3)                         │
│   ├─ fact_evm_native_transfers                                          │
│   └─ fact_evm_transfers (UNION: token + native)                         │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## Appendix C: Key Files Reference

| Category | File | Purpose |
|----------|------|---------|
| **Config** | `dbt_project.yml` | Chain definitions, materializations |
| **Unification Macro** | `macros/sql_operations/build_evm_union_all_sql.sql` | Config-driven UNION ALL |
| **Incremental Macros** | `macros/incremental/build_*.sql` | Date/hash filtering |
| **Goldsky Macro** | `macros/goldsky/goldsky_hex_to_number.sql` | Hex conversion |
| **Chain Dimension** | `models/dimensions/chains/gold/gold_chains_metadata.sql` | Chain attributes |
| **Registry** | `models/registries/int_evm_chain_event_registry.sql` | Rare event tracking |
| **Observability** | `models/observability/tables/int_evm_fact_table_observations.sql` | Coverage tracking |

---

*End of Review*
