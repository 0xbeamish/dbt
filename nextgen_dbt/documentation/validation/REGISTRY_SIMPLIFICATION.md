# Registry Simplification - Summary of Changes

**Date**: 2026-01-14
**Status**: Implemented - Ready for Testing

---

## Overview

Simplified the EVM fact table chain-aware incremental loading system by removing registry dependency from core incremental logic. Registry is now a pure observability table.

## What Changed

### 1. Macro: `build_evm_union_all_sql.sql` ✅

**Before**: Queried `int_evm_fact_chain_registry` table at compile time to detect new chains

**After**: Queries the target table (`{{ this }}`) directly at compile time

**Key Change**:
```sql
-- BEFORE:
{% set registry_relation = adapter.get_relation(
    database='CORE', schema='EVM', identifier='fact_evm_chain_registry'
) %}
select distinct artemis_chain_id from {{ registry_relation }}
where fact_type = '{{ fact_type }}' and record_count > 0

-- AFTER:
select distinct artemis_chain_id from {{ this }}
```

**Benefits**:
- Simpler (no registry existence checks)
- Faster (metadata-only scan on clustered column)
- No registry dependency

### 2. Macro: `build_chain_date_pred_filter.sql` ✅

**Before**: Checked if registry exists, returned `1=1` if missing (dangerous)

**After**: Always returns safe date-based predicate

**Key Change**:
```sql
-- BEFORE:
{%- if not registry_available -%}
    {%- do return("1=1") -%}  -- DANGEROUS!
{%- endif -%}

-- AFTER:
{%- set prefix = "dbt_internal_dest." -%}
{%- set chain_map = get_artemis_chain_id_map() -%}
{# Always returns date predicate, never 1=1 #}
```

**Benefits**:
- No "1=1" fallback time-bomb
- Simpler logic
- No registry dependency

### 3. Fact Tables: `fact_evm_{events,blocks,transactions,traces}.sql` ✅

**Before**: Used post-hook to update registry after each run

**After**: No post-hooks

**Key Changes**:
```sql
-- BEFORE:
-- depends_on: {{ ref('int_evm_fact_chain_registry') }}
{{ config(
    post_hook=update_registry_for_fact_table('events'),
    ...
) }}

-- AFTER:
-- No registry dependency
{{ config(
    ...  # No post-hook
) }}
```

**Benefits**:
- No post-hook execution cost
- No OR condition performance risk
- Simpler config

### 4. Registry Model: `int_evm_fact_chain_registry.sql` ✅

**Before**: Updated via post-hooks (complex, outside DAG)

**After**: Normal incremental model that queries fact tables

**Key Change**:
```sql
-- BEFORE: Scaffold approach with post-hook updates
with scaffold as ({{ generate_chain_registry_scaffold() }})
select ... from scaffold left join existing_data
-- Updated by post-hooks (outside DAG)

-- AFTER: Simple union + aggregation (normal dbt pattern)
with all_fact_data as (
    select 'blocks' as fact_type, * from {{ ref('fact_evm_blocks') }}
    union all
    select 'events' as fact_type, * from {{ ref('fact_evm_events') }}
    ...
)
select fact_type, artemis_chain_id, min(...), max(...) from all_fact_data
```

**Benefits**:
- Normal dbt pattern (like event signature registry)
- No post-hooks
- Clearly a derived/reporting table
- Uses `ingested_at` for incremental

### 5. Post-Hook Macro: `update_registry_for_fact_table.sql`

**Status**: No longer used, can be deleted

**Decision**: Keep for now (historical reference), delete in future PR

---

## Files Changed

1. ✅ `/macros/combine_chains/build_evm_union_all_sql.sql`
2. ✅ `/macros/incremental/build_chain_date_pred_filter.sql`
3. ✅ `/models/chains/evm/all/fact_evm_events.sql`
4. ✅ `/models/chains/evm/all/fact_evm_blocks.sql`
5. ✅ `/models/chains/evm/all/fact_evm_transactions.sql`
6. ✅ `/models/chains/evm/all/fact_evm_traces.sql`
7. ✅ `/models/chains/evm/registries/int_evm_fact_chain_registry.sql`

## Files to Delete (Future PR)

- `/macros/hooks/update_registry_for_fact_table.sql` (no longer referenced)

---

## Testing Plan

### Test 1: Compile Check

```bash
dbt compile --select fact_evm_events fact_evm_blocks fact_evm_transactions fact_evm_traces
```

**Expected**: Compiles successfully, no errors

### Test 2: Registry Independence Check

```bash
# Drop registry to verify fact tables don't depend on it
# This would have failed before (1=1 fallback), should work now
dbt run --select fact_evm_events --vars '{"lookback_days": 3}'
```

**Expected**: Runs successfully even if registry is missing/empty

### Test 3: New Chain Addition (Cold Start)

```bash
# Scenario: Target table doesn't exist (first run)
# Expected: All chains load with WHERE 1=1
dbt run --select fact_evm_events --full-refresh
dbt run --select fact_evm_events  # Incremental
```

**Verify**:
```sql
-- Check logs for chain detection
-- Should see: "Found N existing chains in target table"
```

### Test 4: New Chain Addition (Warm Start)

**Before**: Add a new chain to `dbt_project.yml`

```yaml
vars:
  evm_chains:
    - name: ethereum
      # ... existing
    - name: new_chain  # <-- NEW
      model_ref: silver_new_chain
      fact_types: ['blocks', 'events', 'transactions', 'traces']
```

**Run**:
```bash
dbt run --select fact_evm_events
```

**Verify**:
```sql
-- Check compiled SQL includes new chain with WHERE 1=1
-- Check that existing chains have WHERE block_date >= ...

-- After run, check data loaded
SELECT
    artemis_chain_id,
    min(block_date) as earliest,
    max(block_date) as latest,
    count(*) as row_count
FROM GOLD.EVM.fact_events
GROUP BY 1
ORDER BY 1;
-- Expected: new_chain_id has full history, others have recent data
```

### Test 5: Registry as Observability

```bash
# Registry should be runnable independently
dbt run --select int_evm_fact_chain_registry
```

**Verify**:
```sql
-- Check registry has metadata
SELECT
    fact_type,
    artemis_chain_id,
    first_seen_at,
    last_seen_at,
    record_count,
    datediff(day, last_seen_at, current_date) as days_stale
FROM CORE.EVM.fact_evm_chain_registry
ORDER BY fact_type, artemis_chain_id;
```

**Expected**: Shows all chains in all fact tables with accurate metadata

### Test 6: Force Full Chain

```bash
dbt run --select fact_evm_events --vars '{"force_full_chains": ["ethereum"]}'
```

**Verify**:
```sql
-- Check compiled SQL shows ethereum with WHERE 1=1
-- Check logs for "(FORCED)" annotation
```

### Test 7: Performance Check (Post-Hook Removed)

```sql
-- Check query history to confirm no post-hook queries
SELECT
    query_text,
    start_time,
    total_elapsed_time / 1000 as seconds
FROM snowflake.account_usage.query_history
WHERE query_text ILIKE '%fact_evm_chain_registry%'
  AND query_text ILIKE '%MERGE%'
  AND start_time >= dateadd(hour, -1, current_timestamp())
ORDER BY start_time DESC;
```

**Expected**: No MERGE queries to registry (no post-hooks firing)

---

## Rollback Plan

If issues arise:

```bash
# Rollback to previous commit
git revert HEAD

# Or cherry-pick the last working commit
git log --oneline  # Find commit hash before changes
git checkout <commit_hash> -- nextgen_dbt/macros nextgen_dbt/models
```

---

## Performance Impact

### Expected Improvements

1. **Post-Hook Elimination**: No more registry MERGE after every fact table run
   - Before: 4 post-hook MERGEs per run (one per fact table)
   - After: 0 post-hooks
   - Savings: ~1-2 minutes per run (depending on post-hook query time)

2. **Simpler Predicates**: No registry availability checks
   - Before: Check registry exists, query it, handle missing case
   - After: Direct target query
   - Savings: Negligible (both are fast), but cleaner code

3. **No "1=1" Risk**: Removed dangerous fallback
   - Before: If registry deleted, could cause $1000+ query
   - After: Always uses safe date predicate
   - Risk reduction: Significant

### Expected Costs (Minimal)

1. **Target Query per Fact Type**: `SELECT DISTINCT artemis_chain_id FROM {{ this }}`
   - Cost: Metadata-only scan (clustered column)
   - Time: <1 second
   - Frequency: Once per fact table per compile

2. **Registry Update**: Now queries 4 fact tables instead of being fed by post-hooks
   - Cost: Moderate (UNION of 4 tables)
   - Time: ~30-60 seconds
   - Frequency: Only when running registry model explicitly
   - Mitigation: Run registry separately, not with every fact table run

**Net Impact**: Positive (post-hook removal > registry query cost)

---

## Architecture Comparison

### Before (Complex)

```
┌─────────────────────────────────────────────────────────┐
│ COMPILE: Macros query registry (stale data)           │
├─────────────────────────────────────────────────────────┤
│ EXECUTE: Registry runs first (maintains scaffold)      │
│          Fact tables run second (use stale registry)   │
├─────────────────────────────────────────────────────────┤
│ POST-HOOK: Each fact table MERGEs into registry       │
│            (expensive OR condition, potential full scan)│
└─────────────────────────────────────────────────────────┘
```

### After (Simple)

```
┌─────────────────────────────────────────────────────────┐
│ COMPILE: Macros query target table (current data)     │
├─────────────────────────────────────────────────────────┤
│ EXECUTE: Fact tables run (no registry dependency)      │
├─────────────────────────────────────────────────────────┤
│ POST-HOOK: None                                        │
└─────────────────────────────────────────────────────────┘

┌─────────────────────────────────────────────────────────┐
│ OPTIONAL: Run registry for observability               │
│           (normal incremental model)                    │
└─────────────────────────────────────────────────────────┘
```

---

## Key Benefits

1. ✅ **Simpler**: Removed 100+ lines of complex orchestration logic
2. ✅ **Faster**: No post-hooks (saves 1-2 min per run)
3. ✅ **Safer**: No "1=1" fallback time-bomb
4. ✅ **More correct**: Queries current target state, not stale registry
5. ✅ **Easier to understand**: Standard dbt patterns throughout
6. ✅ **Preserved observability**: Registry still exists for monitoring

---

## Next Steps

1. ✅ Code changes complete
2. ⏳ Run Test 1: Compile check
3. ⏳ Run Test 2-6: Functional tests
4. ⏳ Run Test 7: Performance verification
5. ⏳ Monitor first production run
6. ⏳ Update team documentation
7. ⏳ Consider deleting `update_registry_for_fact_table.sql` macro

---

## Questions/Discussion

1. **Registry update frequency**: When should we run `int_evm_fact_chain_registry`?
   - Option A: After every fact table run (current behavior via post-hooks)
   - Option B: Scheduled separately (daily/weekly)
   - Option C: On-demand only
   - **Recommendation**: Option B or C (it's observability only now)

2. **Registry query cost**: The new registry unions 4 fact tables
   - If this becomes expensive, we can:
     - Add date filters to limit scan
     - Make it a view instead of table
     - Run it less frequently
   - **Recommendation**: Monitor, likely fine

3. **Delete post-hook macro?**
   - Keep for historical reference? Or delete immediately?
   - **Recommendation**: Delete in next PR (after validation period)

---

## Related Documentation

- Original issue: Registry complexity adding performance risk
- Code reviews:
  - `/documentation/code_reviews/evm_fact_table_chains_registry/claude_code_synthesis_review.md`
  - `/documentation/code_reviews/evm_fact_table_chains_registry/claude_evm_registry_code_review.md`
  - `/documentation/code_reviews/evm_fact_table_chains_registry/gemini_evm_fact_table_registry_review.md`
  - `/documentation/code_reviews/evm_fact_table_chains_registry/openai_evm_registry_incremental_architecture_code_review.md`
- Decoded events comparison: `/documentation/code_reviews/evm_decoded_events_event_detection/`
