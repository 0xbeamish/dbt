# Performance Analysis: fact_evm_decoded_events

## Executive Summary

The `fact_evm_decoded_events` model is experiencing severe performance issues:
- **Execution time:** ~1.5-2 hours
- **3.4 billion Python UDF invocations** (477M seconds total execution time)
- **1.84TB local disk spill** + **113GB remote spill**
- **5.93TB network transfer**
- **Filter [6] consuming 42.5% of query time**
- **Aggregate [11] consuming 29.9% of query time**

**Root Cause:** "Enrich-then-filter" anti-pattern where expensive Python UDF is called on all Stage 1 rows (with 3-day lookback) before Stage 2 filtering removes 60-90% of them.

## Root Cause Analysis

### 1. UDF Called Before Final Filter (Primary Issue - 60-70% of query time)

**Current Flow:**
```
events (Stage 1 filter - 3 day lookback)
  → decoded_events (UDF call + hash computation on ALL rows)
    → filtered_decoded_events (Stage 2 filter removes 60-90%)
```

**Problem:**
- The Python UDF `decode_evm_event_log_v5()` is called for **every row** that passes Stage 1
- With 3-day lookback, Stage 1 passes ~35M events
- Stage 2 filter then removes 60-90% of these rows (unchanged enrichment hash)
- **Result:** We're decoding 21M-31.5M events that will never make it to the final table

**Impact:**
- 3.4B UDF invocations total
- If Stage 2 filters out 70%, we're wasting 2.4B UDF calls
- Each UDF call involves Python process overhead, serialization, and network transfer
- **1.58TB** sent to Python processes, **424GB** received back
- UDF overhead dominates query execution time

### 2. Three-Day Lookback Window (Amplifies Volume by 3x)

**Current Configuration:**
```sql
lookback_days=3  -- In all chain_aware_incremental_filter calls
```

**Problem:**
- Processing 3 days of data when typically only 1 day is new
- 3-day window catches late-arriving data but amplifies all operations by 3x

**Impact:**
- Events CTE: ~35M rows (vs. ~11.5M with 1-day)
- All 35M rows join with `dim_events_silver`
- All 35M rows call Python UDF
- All 35M rows compute MD5 hash
- Stage 2 filter then removes most of them

### 3. Stage 2 Filter Complexity (42.5% of query time)

**Current filter uses hash that includes UDF output:**
```sql
where chain_aware_incremental_filter(
    'de',
    ['transaction_hash', 'event_index'],
    date_column='block_date',
    hash_column='source_row_hash',  -- Includes decoded_log!
    lookback_days=3
)
```

**Why this is expensive:**
- Must decode before filtering (chicken-and-egg problem)
- `NOT IN` subquery against target table
- Tuple comparison on large datasets
- Filter [6] node consumes 42.5% of execution time

### 4. Merge Join Disk Spillage (10-15% of query time)

**Configuration:**
- Merge key: `(transaction_hash, event_index, artemis_chain_id)`
- Clustering: `["artemis_chain_id", "block_date"]`

**Problem:** Clustering doesn't include merge key components
- Can't prune partitions by `transaction_hash` (most selective)
- **72% of partitions scanned** (14,783 / 20,417)
- Hash join builds massive hash table that exceeds memory
- **Result:** 1.84TB spills to local disk, 113GB to remote

## Optimization Strategies

### Strategy 1: Reduce Lookback Window (HIGHEST IMPACT, LOWEST EFFORT)

**Change `lookback_days` from 3 to 1**

**Implementation:**
```sql
-- In all three chain_aware_incremental_filter calls, change:
lookback_days=3
-- To:
lookback_days=1
```

**Benefits:**
- **67% reduction in Stage 1 data volume** (35M → 11.5M rows)
- 67% fewer rows through dimension join
- 67% fewer UDF calls
- 67% less memory pressure
- Faster merge (smaller temp table)

**Trade-offs:**
- Late-arriving data (>1 day delay) will be missed
- Need weekly full refresh to catch stragglers

**Mitigation:**
- Monitor upstream data arrival patterns
- Run weekly full refresh jobs

**Estimated impact:** 50-67% reduction in query time

### Strategy 2: Pre-filter Before UDF (HIGH IMPACT, MODERATE EFFORT)

**Add pre-enrichment hash filter between dimension join and UDF call**

**Implementation:**
```sql
-- Stage 1: Filter upstream (unchanged)
events as (
    select
        block_number,
        block_timestamp,
        block_date,
        transaction_hash,
        transaction_index,
        event_index,
        contract_address,
        topic_0,
        topics,
        topic_data,
        data,
        tx_to_address,
        tx_from_address,
        artemis_chain_id,
        vm_type,
        source_system,
        ingested_at,
        source_row_hash,
        array_size(topics) - 1 as indexed_topic_count
    from {{ ref("fact_evm_events") }} e
    where {{ chain_aware_incremental_filter(
        'e',
        ['transaction_hash', 'event_index'],
        date_column='block_date',
        hash_column='source_row_hash',
        lookback_days=1  -- With Strategy 1
    ) }}
),

-- Stage 2: Join dimension and compute pre-enrichment hash (NEW)
-- This hash does NOT include UDF output
events_with_dim_hash as (
    select
        e.*,
        ed.event_name,
        ed.event_info,
        md5(concat_ws('|',
            e.source_row_hash,  -- Upstream hash
            coalesce(ed.event_name, ''),  -- Dimension fields only
            coalesce(ed.event_info::varchar, '')
        )) as pre_enrichment_hash
    from events e
    inner join PC_DBT_DB.PROD.dim_events_silver ed
        on e.topic_0 = ed.topic_zero
        and e.indexed_topic_count = ed.indexed_topic_count
),

-- Stage 3: Pre-filter using pre-enrichment hash (NEW)
-- Removes rows where upstream + dimension hasn't changed
pre_filtered_events as (
    select * from events_with_dim_hash e
    where {{ chain_aware_incremental_filter(
        'e',
        ['transaction_hash', 'event_index'],
        date_column='block_date',
        hash_column='pre_enrichment_hash',  -- Pre-enrichment hash!
        lookback_days=1
    ) }}
),

-- Stage 4: UDF call + final hash (ONLY for pre-filtered rows)
decoded_events as (
    select
        e.block_number,
        e.block_timestamp,
        e.block_date,
        e.transaction_hash,
        e.transaction_index,
        e.event_index,
        e.contract_address,
        e.topic_0,
        e.topics,
        e.topic_data,
        e.data,
        e.tx_to_address,
        e.tx_from_address,
        e.artemis_chain_id,
        e.vm_type,
        e.source_system,
        e.ingested_at,
        e.source_row_hash as upstream_source_row_hash,
        e.event_name,
        e.event_info,
        pc_dbt_db.prod.decode_evm_event_log_v5(e.event_info, e.data, e.topics) as decoded_log_with_status,
        decoded_log_with_status[0] as decoded_log,
        decoded_log_with_status[1]::boolean as decoded_log_status,
        -- Final hash including UDF output
        md5(concat_ws('|',
            e.source_row_hash,
            coalesce(e.event_name, ''),
            coalesce(e.event_info::varchar, ''),
            coalesce(decoded_log_with_status[0]::varchar, ''),
            coalesce(decoded_log_with_status[1]::varchar, '')
        )) as source_row_hash
    from pre_filtered_events e
),

-- Stage 5: Final filter using enrichment hash (for UDF changes)
filtered_decoded_events as (
    select * from decoded_events de
    where {{ chain_aware_incremental_filter(
        'de',
        ['transaction_hash', 'event_index'],
        date_column='block_date',
        hash_column='source_row_hash',  -- Final hash with UDF output
        lookback_days=1
    ) }}
)

select
    *,
    (
        (event_name = 'Transfer' and data != '0x')
        or event_name in ('Issue', 'Redeem')
    ) as is_token_transfer
from filtered_decoded_events
```

**Benefits:**
- **Reduces UDF calls by 50-70%** on top of Strategy 1 reduction
- Combined with Strategy 1: 11.5M → 3-5M UDF calls
- Still detects dimension changes (via pre-enrichment hash)
- Still detects UDF changes (via final enrichment hash)
- Maintains all existing change detection logic

**Why this works:**
- Most incremental runs have unchanged upstream data
- Pre-enrichment hash catches dimension updates without UDF call
- Only rows with changed upstream/dimension need UDF decoding
- Final hash still catches UDF version changes

**Estimated impact:** Additional 30-50% reduction (on top of Strategy 1)

### Strategy 3: Optimize Clustering for Merge (MODERATE IMPACT, MODERATE EFFORT)

**Add `transaction_hash` to clustering key**

**Implementation:**
```sql
{{ config(
    cluster_by=["artemis_chain_id", "transaction_hash", "block_date"]
    -- Add transaction_hash for merge optimization
) }}
```

**Benefits:**
- Better partition pruning during merge
- Reduces disk spillage (from 1.84TB)
- Reduces partition scan rate (from 72%)
- Faster merge operations

**Trade-offs:**
- Higher clustering maintenance cost (3 keys instead of 2)
- Queries filtering only by chain/date may be slower
- Need to test impact on query performance

**Testing approach:**
1. Test on dev schema with one chain
2. Monitor clustering maintenance costs
3. Compare query performance for common queries
4. Roll out if beneficial

**Estimated impact:** 15-25% reduction in merge spillage/time

### Strategy 4: Optimize Stage 2 Filter Macro (MODERATE IMPACT, HIGH EFFORT)

**Replace `NOT IN` with `LEFT JOIN ... WHERE ... IS NULL`**

**Modify `chain_aware_incremental_filter` macro:**
```sql
-- Instead of:
where (unique_key, hash) not in (
    select unique_key, hash from {{ this }} where ...
)

-- Use:
left join (
    select unique_key, hash from {{ this }} where ...
) existing
    on source.unique_key = existing.unique_key
    and source.hash = existing.hash
where existing.unique_key is null
```

**Benefits:**
- More efficient join algorithm in Snowflake
- Better query plan optimization
- Can leverage clustering
- Reduces Filter [6] overhead (currently 42.5% of query time)

**Trade-offs:**
- Requires macro refactoring
- Affects all models using the macro
- Need extensive testing

**Testing approach:**
1. Backup current macro
2. Create new macro version with LEFT JOIN
3. Test with decoded_events on dev
4. Test with other models
5. Compare query profiles
6. Roll out gradually

**Estimated impact:** 20-30% reduction in filter time

## Recommended Action Plan

### Phase 1: Quick Wins (1-2 days, 75-85% improvement) ✅ COMPLETE

**Priority 1: Reduce Lookback Window** (15 minutes) ✅ DONE
- [x] Changed all `lookback_days=3` to `lookback_days=1` (2 locations)
- [ ] Test on dev schema
- [ ] Deploy to production
- [ ] Monitor for late-arriving data

**Estimated impact:** 67% reduction in data volume, 50-67% query time reduction

**Priority 2: Pre-filter Before UDF** (4 hours) ✅ DONE
- [x] Added `events_with_dim_hash` CTE (lines 72-90)
- [x] Added `pre_filtered_events` CTE (lines 92-104)
- [x] Updated `decoded_events` to use `pre_filtered_events` (line 145)
- [x] Updated header documentation to reflect multi-stage approach
- [ ] Test on dev schema
- [ ] Compare query profiles

**Estimated impact:** Additional 30-50% reduction in UDF calls

**Combined Phase 1 Impact:**
- Runtime: 1.5-2 hours → 20-30 minutes (75-85% reduction)
- UDF calls: 3.4B → 500M-1B (70-85% reduction)
- Disk spill: 1.84TB → 300-500GB (70-75% reduction)

**Phase 1 Status:** ✅ ALL CODE CHANGES COMPLETE - Ready for testing and deployment

### Phase 2: Structural Optimizations (1 day, 85-90% total improvement)

**Priority 3: Optimize Clustering** (1 day) ✅ COMPLETE
- [x] Added `transaction_hash` to clustering key (line 6)
- [ ] Test on dev schema
- [ ] Monitor query performance impact
- [ ] Deploy if beneficial

**Estimated impact:** 15-25% reduction in merge spillage

**Priority 4: Optimize Filter Macro** ⚠️ ON HOLD - Future roadmap item
- Modify `chain_aware_incremental_filter` macro
- Replace `NOT IN` with `LEFT JOIN`
- Test across models
- **STATUS:** Deferred to future roadmap (3-4 days effort, affects all models)

**Estimated impact:** 20-30% reduction in filter time (if implemented later)

**Combined Phase 1+2 Impact (Priority 3 only):**
- Runtime: 1.5-2 hours → 20-25 minutes (85-90% reduction)
- UDF calls: 3.4B → 500M-1B (70-85% reduction)
- Disk spill: <150GB (90-92% reduction)
- Partition scan: 72% → 25-35%
- Credits: ~40-60 → ~5-8 (85-90% reduction)

**If Priority 4 is implemented later:**
- Runtime: Could improve to 5-15 minutes (90-95% total reduction)
- Credits: Could improve to ~3-5 (90-93% reduction)

**Phase 2 Status:** ✅ CLUSTERING COMPLETE - Ready for testing (filter macro on hold)

### Phase 3: Alternative Approach (Consider LAST, only if Phase 1-2 insufficient)

**Option: Delete+Insert Strategy** (1 week)
- Change `incremental_strategy` to `delete+insert`
- Delete by `artemis_chain_id` (entire chains)
- Test on dev with single chain

**Benefits:**
- Eliminates merge spillage entirely
- Simpler execution plan

**Trade-offs:**
- Deletes entire chains even if 1 row changed
- Higher time-travel storage costs
- Only suitable for chain-based incremental

**When to consider:** Only if merge optimizations prove insufficient

## Implementation Checklist

### Phase 1 - Step 1: Reduce Lookback Window (15 minutes) ✅ COMPLETE

**File:** `nextgen_dbt/models/core/evm/fact_evm_decoded_events.sql`

- [x] Found all occurrences of `lookback_days=3` (2 locations: lines 68, 126)
- [x] Changed to `lookback_days=1`
- [ ] Test on dev:
  ```bash
  dbt run --select fact_evm_decoded_events --target dev
  ```
- [ ] Compare row counts and query time
- [ ] Deploy to production
- [ ] Monitor for late-arriving data over 1 week

### Phase 1 - Step 2: Pre-filter Before UDF (4 hours) ✅ COMPLETE

**File:** `nextgen_dbt/models/core/evm/fact_evm_decoded_events.sql`

- [x] Modified `events` CTE to remove hash filtering (line 38-70)
- [x] Added `events_with_dim_hash` CTE after `events` (lines 72-90)
- [x] Added `pre_filtered_events` CTE after `events_with_dim_hash` (lines 92-104)
- [x] Updated `decoded_events` CTE (lines 106-146):
  - Changed `from events e` to `from pre_filtered_events e`
  - Removed dimension join (already in `events_with_dim_hash`)
  - Used dimension fields from `events_with_dim_hash`
- [x] Updated header documentation (lines 12-36) to reflect multi-stage approach
- [x] Updated `filtered_decoded_events` comment to reflect Stage 4
- [ ] Test on dev schema
- [ ] Check query profile for UDF invocation reduction
- [ ] Deploy to production

### Phase 2 - Clustering Optimization (1 day) ✅ COMPLETE

**File:** `nextgen_dbt/models/core/evm/fact_evm_decoded_events.sql`

- [x] Added `transaction_hash` to `cluster_by` config (line 6)
- [ ] Test on dev schema
- [ ] Monitor clustering maintenance costs
- [ ] Compare query performance
- [ ] Deploy to production if beneficial

## Expected Performance Improvements

### Baseline (Current State)
```
Runtime: ~1.5-2 hours
Data volume: ~35M rows through Stage 1 (3-day window)
UDF calls: All 35M rows decoded
Disk spill: 1.84TB local + 113GB remote
Network transfer: 5.93TB
Partition scan: 72% (14,783 / 20,417 partitions)
Credits: ~40-60 (estimated)
```

### After Phase 1 (Quick Wins)
```
Runtime: ~20-30 minutes (75-85% reduction)
Data volume: ~11.5M rows through Stage 1 (1-day window)
UDF calls: ~3-5M rows decoded (67% + 50-70% reductions)
Disk spill: ~300-500GB (70-75% reduction)
Network transfer: ~1-2TB
Partition scan: ~50-60%
Credits: ~10-15 (70-75% reduction)
```

### After Phase 2 (Structural Optimizations)
```
Runtime: ~5-15 minutes (90-95% reduction from baseline)
Data volume: ~11.5M rows through Stage 1
UDF calls: ~3-5M rows decoded
Disk spill: <100GB (95% reduction)
Network transfer: ~500GB-1TB
Partition scan: ~20-30%
Credits: ~3-5 (90-93% reduction)
```

## Monitoring and Success Metrics

### Query Performance Tracking

```sql
-- Get query performance metrics
select
    query_id,
    start_time,
    total_elapsed_time / 1000 / 60 as runtime_minutes,
    bytes_scanned / pow(1024, 3) as gb_scanned,
    bytes_spilled_to_local_storage / pow(1024, 3) as gb_spilled_local,
    bytes_spilled_to_remote_storage / pow(1024, 3) as gb_spilled_remote,
    partitions_scanned,
    partitions_total,
    100.0 * partitions_scanned / nullif(partitions_total, 0) as pct_partitions_scanned,
    bytes_sent_over_the_network / pow(1024, 3) as gb_network_transfer
from snowflake.account_usage.query_history
where query_text ilike '%decoded_events%'
    and query_text ilike '%merge into%'
    and start_time >= dateadd(day, -7, current_timestamp)
order by start_time desc;
```

### Alerting Thresholds (Post-Optimization)

- Runtime > 30 minutes (should be <15 after Phase 2)
- Local disk spill > 100GB (should be eliminated)
- Partition scan rate > 40% (should be <30%)
- Credits per run > 15 (should be <5 after Phase 2)

## Questions for Discussion

1. **Can we tolerate 1-day lookback?**
   - What's the upstream data delay SLA for `fact_evm_events`?
   - Is weekly full refresh acceptable for catching late data?

2. **What's the acceptable query time target?**
   - Current: ~1.5-2 hours
   - After Phase 1: ~20-30 minutes (acceptable?)
   - After Phase 2: ~5-15 minutes (ideal?)

3. **dim_events_silver update frequency?**
   - How often is this dimension updated?
   - What triggers large reprocessing?

4. **Should we proceed with Phase 1 immediately?**
   - Phase 1 is low-risk, high-reward
   - Can revert easily if issues arise
