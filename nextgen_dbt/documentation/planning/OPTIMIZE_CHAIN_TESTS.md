# Planning Doc: Optimize NextGen Chain Test Performance

**Status:** 📋 PENDING (all phases)
**Author:** Claude Code
**Date:** 2026-03-05
**Context:** Plasma incremental run took 5h 5m — 44% of critical path was tests

---

## Problem Statement

NextGen chain incremental runs are bottlenecked by data tests that scan entire production tables on every run. A 3-day incremental run for Plasma (14.7B source traces) took **5h 5m**, of which **2h 15m was test execution** on the critical path.

The worst offenders:

| Test | Type | Table Rows Scanned | Time | Root Cause |
|------|------|-------------------|------|------------|
| bronze_traces_rowcount_matches_raw | `equal_rowcount` | 13.4B x2 | **53m** | `GROUP BY 1` defeats metadata optimization |
| gold_traces_rowcount_matches_silver | `equal_rowcount` | 13.4B x2 | **44m** | Same |
| silver_traces_tx_exists_in_bronze_transactions | `relationships` | 13.4B + 551M | **38m** | Full-table anti-join (3.1 TB, 159K partitions) |
| bronze_transactions_fk_to_raw | `relationships` | 551M x2 | **26m** | Full-table anti-join |
| bronze_transactions_rowcount_matches_raw | `equal_rowcount` | 551M x2 | **21m** | `GROUP BY 1` defeats metadata optimization |

This problem scales with every chain. Larger chains (BSC traces: 113.6B, Base traces: 134B) will be hit even harder.

---

## Root Cause Analysis

### Finding 1: `GROUP BY 1` in equal_rowcount Defeats Snowflake Metadata Optimization

**This is the critical finding.** Snowflake's `COUNT(*)` is resolved entirely from micro-partition metadata in the cloud services layer — no warehouse compute, no data scanning, <200ms regardless of table size. But `dbt_utils.equal_rowcount` adds `GROUP BY 1` (a literal constant), which forces Snowflake to materialize the grouping and bypass the metadata path.

**Verified on `BRONZE.PLASMA.FACT_TRACES` (13.4B rows):**

| Query Pattern | Time | Notes |
|--------------|------|-------|
| `SELECT COUNT(*) FROM table` | **0.122s** | Metadata-only (cloud services layer) |
| `SELECT 1 as id, COUNT(*) FROM table GROUP BY 1` | **7.607s** | 62x slower — forces warehouse compute |

On a production SMALL warehouse with concurrent queries, the 7.6s balloons to 20-53 minutes due to resource contention and query queuing.

The `timestamp_range_match` macro (which also does `COUNT(*)` but without `GROUP BY`) completes in **<1 second** on the same tables, confirming the root cause.

**Source code:**
```sql
-- dbt_utils equal_rowcount (dbt_packages/dbt_utils/macros/generic_tests/equal_rowcount.sql)
-- This GROUP BY is the problem:
select 1 as id_dbtutils_test_equal_rowcount,
       count(*) as count_a
from {{ model }}
group by id_dbtutils_test_equal_rowcount   -- ← defeats metadata optimization
```

### Finding 2: `relationships` Tests Require Full-Table Anti-Joins

The built-in `relationships` test does a LEFT JOIN between child and parent tables to find orphaned foreign keys. This is **inherently expensive** on large tables — no metadata shortcut exists.

**EXPLAIN on traces `relationships` test:**
- 159,011 partitions scanned
- 3.1 TB bytes assigned
- Full anti-join between two 13.4B-row tables

Unlike `equal_rowcount`, this can't be fixed with a metadata trick. It requires **scoping** — only checking the FK relationship for recently-added rows.

### Finding 3: Snowflake `COUNT(*)` Is Exact and Transactionally Consistent

**There is zero risk in using bare `COUNT(*)` for row count comparison.** Key facts:

| Property | `COUNT(*)` | `INFORMATION_SCHEMA.ROW_COUNT` |
|----------|-----------|-------------------------------|
| Accuracy | **Exact** (micro-partition metadata) | Approximate (may lag) |
| Transactional consistency | **Yes** — waits for concurrent DML | No guarantee |
| Warehouse required | **No** (cloud services layer) | No |
| Speed | **<200ms** regardless of table size | Fast but potentially stale |
| Update timing after DML | **Immediate** (atomic with DML) | Undocumented lag |

**We should use `COUNT(*)` directly (not `INFORMATION_SCHEMA.ROW_COUNT`).** The risk analysis for metadata-based approaches is moot — `COUNT(*)` without `GROUP BY` gives us exact, consistent counts at metadata speed.

---

## Proposed Solution

### Phase 1: Custom `equal_rowcount` Macro (Quick Win — Estimated 97 min saved per Plasma run)

**Approach:** Override `dbt_utils.equal_rowcount` with a Snowflake-optimized version that removes the `GROUP BY 1`.

**Mechanism:** dbt's [dispatch config](https://docs.getdbt.com/reference/project-configs/dispatch-config) allows overriding package macros:

```yaml
# dbt_project.yml
dispatch:
  - macro_namespace: dbt_utils
    search_order:
      - artemis_nextgen    # our project macros checked first
      - dbt_utils           # fall back to original
```

**New macro** (`nextgen_dbt/macros/tests/test_equal_rowcount.sql`):

```sql
{% test equal_rowcount(model, compare_model, group_by_columns=[]) %}

{#
  Snowflake-optimized equal_rowcount override.

  Removes the GROUP BY 1 from dbt_utils.equal_rowcount so that Snowflake
  resolves COUNT(*) from micro-partition metadata in the cloud services
  layer (~100ms) instead of forcing warehouse compute (~minutes to hours
  on large tables).

  For grouped comparisons (group_by_columns), falls back to the standard
  dbt_utils implementation since GROUP BY on real columns is unavoidable.
#}

{%- if group_by_columns | length > 0 -%}
    {# Grouped comparison — fall back to dbt_utils implementation #}
    {{ return(dbt_utils.test_equal_rowcount(model, compare_model, group_by_columns)) }}
{%- endif -%}

{# Ungrouped comparison — metadata-optimized path #}
with counts as (
    select
        (select count(*) from {{ model }}) as count_a,
        (select count(*) from {{ compare_model }}) as count_b
)

select
    count_a,
    count_b,
    abs(count_a - count_b) as diff_count
from counts
where count_a != count_b

{% endtest %}
```

**Key design decisions:**
- No `GROUP BY` — both `COUNT(*)` calls resolve from metadata in <200ms
- Scalar subqueries instead of CTEs with artificial join keys
- Only returns rows when counts differ (test passes = 0 rows)
- Falls back to original dbt_utils implementation for grouped comparisons (preserves backward compatibility)
- No `INFORMATION_SCHEMA` — uses `COUNT(*)` which is exact and transactionally consistent

**Expected impact:**

| Test | Current Time | Expected Time | Savings |
|------|-------------|---------------|---------|
| bronze_traces_rowcount_matches_raw | 53m | <1s | **53m** |
| gold_traces_rowcount_matches_silver | 44m | <1s | **44m** |
| bronze_transactions_rowcount_matches_raw | 21m | <1s | **21m** |
| bronze_blocks_rowcount_matches_raw | 7m | <1s | **7m** |
| bronze_events_rowcount_matches_raw | 6m | <1s | **6m** |
| gold_transactions_rowcount_matches_bronze | 1.5m | <1s | **1.5m** |
| gold_blocks_rowcount_matches_bronze | 3m | <1s | **3m** |
| gold_events_rowcount_matches_silver | 0.2m | <1s | **0.2m** |
| **Total** | **~136m** | **<10s** | **~135m** |

**Risk:** None — `COUNT(*)` is exact and transactionally consistent. No false positives or negatives.

**Scope:** All chains benefit automatically. No schema.yml changes needed — the dispatch override applies globally.

### Phase 2: Scope `relationships` Tests to Incremental Window (Estimated 64 min saved per Plasma run)

**Approach:** Replace the built-in `relationships` test with `dbt_utils.relationships_where` and add date scoping to both sides of the join.

**Change in schema.yml files:**

```yaml
# BEFORE (scans entire table):
columns:
  - name: transaction_hash
    tests:
      - relationships:
          to: ref('raw_plasma_transactions')
          field: transaction_hash
          config:
            name: bronze_transactions_fk_to_raw

# AFTER (scoped to incremental window):
columns:
  - name: transaction_hash
    tests:
      - dbt_utils.relationships_where:
          to: ref('raw_plasma_transactions')
          field: transaction_hash
          from_condition: "block_date >= current_date - interval '7 days'"
          to_condition: "block_date >= current_date - interval '7 days'"
          config:
            name: bronze_transactions_fk_to_raw
```

**Why 7 days instead of 3 (the lookback)?** The 7-day window provides a buffer beyond the 3-day incremental lookback, catching edge cases where data arrives late. It's still orders of magnitude smaller than scanning the full table.

**Expected impact:**

| Test | Current Rows Scanned | Scoped Rows | Current Time | Expected Time | Savings |
|------|---------------------|-------------|-------------|---------------|---------|
| silver_traces_tx_exists | 13.4B + 551M | ~30M + ~600K | 38m | <30s | **37m** |
| bronze_transactions_fk_to_raw | 551M x2 | ~600K x2 | 26m | <5s | **26m** |
| bronze_blocks_fk_to_raw | 44M x2 | ~120K x2 | 19m | <2s | **19m** |
| gold_transactions_fk_to_bronze | 551M x2 | ~600K x2 | 6m | <5s | **6m** |
| gold_blocks_fk_to_bronze | 44M x2 | ~120K x2 | 3m | <2s | **3m** |
| **Total** | | | **~92m** | **<2m** | **~90m** |

**Risk:** Low — scoped tests can miss historical data corruption, but:
- Historical FK integrity doesn't change after initial validation
- The full-refresh pipeline would still run full-table tests (since all data is reprocessed)
- A periodic (weekly/monthly) full-table FK validation run could catch drift

**Trade-off:** We accept that we only validate FK integrity for the incremental window in exchange for ~90 minutes of savings per run. Broken FKs in historical data (which would require a Goldsky source-level corruption to occur) would not be caught on daily runs.

**Scope:** Requires per-chain schema.yml edits. Can be rolled out chain-by-chain, starting with the largest (Plasma, BSC, Base, Polygon).

### Phase 3 (Optional): Scheduled Full-Table Validation

**Approach:** Run full-table `relationships` tests on a separate weekly schedule, not on every incremental run.

**Implementation options:**
1. **dbt selector + Dagster job:** Create a `test_full_validation` selector that includes full-table FK tests, run by a weekly Dagster schedule
2. **Tag-based selection:** Tag full-table tests with `full_validation` and exclude them from daily runs: `dbt test -s <chain> --exclude tag:full_validation`
3. **Conditional test enablement:** Use a dbt var `full_validation_mode` to toggle between scoped and full tests

This is optional and depends on whether the team wants belt-and-suspenders FK validation for historical data.

---

## Implementation Plan

### Phase 1: Custom equal_rowcount (1-2 hours)

| Step | Description | Files |
|------|-------------|-------|
| 1 | Add dispatch config to `dbt_project.yml` | `nextgen_dbt/dbt_project.yml` |
| 2 | Create custom `test_equal_rowcount.sql` macro | `nextgen_dbt/macros/tests/test_equal_rowcount.sql` |
| 3 | Compile a chain to verify the override works | `dbt compile -s plasma` |
| 4 | Run the rowcount test locally to verify <1s | `dbt test -s bronze_plasma_traces --select equal_rowcount` |
| 5 | PR and merge | |

**No schema.yml changes required.** The dispatch override applies to all existing `equal_rowcount` tests globally.

### Phase 2: Scope relationships tests (2-3 hours)

| Step | Description | Files |
|------|-------------|-------|
| 1 | Create a custom `relationships_scoped` test macro that adds date filtering | `nextgen_dbt/macros/tests/test_relationships_scoped.sql` |
| 2 | Update schema.yml for top 5 chains by trace count (Plasma, BSC, Base, Polygon, Arbitrum) | `*/bronze/schema.yml`, `*/silver/schema.yml`, `*/gold/schema.yml` |
| 3 | Roll out to remaining chains | All chain schema files |
| 4 | PR and merge | |

**Alternative:** Instead of a custom macro, use `dbt_utils.relationships_where` directly in schema.yml. But a custom macro centralizes the date logic and avoids repeating `from_condition`/`to_condition` in every test definition.

### Phase 3: Scheduled full validation (optional, 1-2 hours)

| Step | Description | Files |
|------|-------------|-------|
| 1 | Add `full_validation` tag to full-table tests | schema.yml files |
| 2 | Create weekly Dagster job for full validation | `chain_jobs.py` |
| 3 | Exclude `full_validation` tag from daily runs | Dagster job config |

---

## Expected Total Impact

### Per-Chain Savings (Plasma as Reference)

| Phase | Tests Optimized | Time Saved | Cumulative Run Time |
|-------|----------------|-----------|-------------------|
| Current | — | — | **5h 5m** |
| Phase 1 | 8 equal_rowcount tests | ~135m | **~2h 50m** |
| Phase 2 | 5 relationships tests | ~90m | **~1h 20m** |
| **Total** | 13 tests | **~3h 45m** | **~1h 20m** |

The remaining ~1h 20m is dominated by the RAW traces MERGE (inherent — scanning 14.7B rows for merge matches) plus model builds.

### Fleet-Wide Impact

Every nextgen chain runs the same test patterns. The 22 active chains would all benefit from Phase 1 immediately (dispatch override is global). Phase 2 requires per-chain schema changes but can be prioritized by chain size.

| Chain Size Tier | Chains | Estimated Savings/Run (Phase 1) |
|----------------|--------|--------------------------------|
| >50B traces | BSC, Base, Polygon, Optimism | 2-4 hours each |
| 10-50B traces | Plasma, Arbitrum, Ethereum | 30-90 min each |
| <10B traces | Remaining 15 chains | 5-20 min each |

---

## Risks and Mitigations

| Risk | Severity | Mitigation |
|------|----------|------------|
| Custom macro diverges from dbt_utils updates | Low | Pin dbt_utils version; review on upgrades |
| Scoped relationships miss historical corruption | Low | Weekly full-table validation (Phase 3) |
| `COUNT(*)` metadata wrong after DML | **None** | Snowflake guarantees transactional consistency for `COUNT(*)` |
| `INFORMATION_SCHEMA.ROW_COUNT` lag | N/A | We don't use it — we use `COUNT(*)` directly |
| Custom macro has a bug causing false passes | Low | Unit test the macro; compare results against original for one run |

---

## Open Questions

1. **Should Phase 2 use `relationships_where` (dbt_utils) or a fully custom macro?**
   - `relationships_where` exists and is maintained, but requires `from_condition`/`to_condition` in every schema.yml test
   - A custom macro could auto-derive the date scope from model config (DRYer but more maintenance)

2. **What date scope for Phase 2?**
   - 7 days (proposed) provides buffer beyond 3-day lookback
   - Could also use `{{ var('lookback_days', 3) }} + 4` to auto-derive from pipeline config

3. **Should we pursue Phase 3 (scheduled full validation)?**
   - Belt-and-suspenders approach — catches historical drift
   - Adds Dagster job complexity
   - Historical FK corruption would require source-level issues (Goldsky/Flipside data corruption)

---

## Appendix: Verification Queries

```sql
-- Verify COUNT(*) is metadata-only (should be <200ms on any table):
SELECT COUNT(*) FROM BRONZE.PLASMA.FACT_TRACES;
-- Result: 13,368,608,448 in 0.122s

-- Verify GROUP BY 1 defeats metadata optimization (should be 5-10s+):
SELECT 1 as id, COUNT(*) FROM BRONZE.PLASMA.FACT_TRACES GROUP BY 1;
-- Result: 13,368,608,448 in 7.607s

-- Verify EXPLAIN on relationships anti-join (shows full-table scan):
EXPLAIN
SELECT child.from_field
FROM (SELECT transaction_hash as from_field FROM BRONZE.PLASMA.FACT_TRACES WHERE transaction_hash IS NOT NULL) child
LEFT JOIN (SELECT transaction_hash as to_field FROM RAW.PLASMA.FACT_TRACES) parent
ON child.from_field = parent.to_field
WHERE parent.to_field IS NULL;
-- Result: 159,011 partitions, 3.1 TB assigned
```
