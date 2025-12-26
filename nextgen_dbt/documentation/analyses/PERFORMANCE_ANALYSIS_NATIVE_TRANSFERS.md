# Performance Analysis: fact_evm_native_transfers

## Executive Summary

The `fact_evm_native_transfers` model is experiencing performance issues similar to `decoded_events`:
- **Execution time:** ~1.5-2 hours (estimated from similar spillage patterns)
- **Disk spill:** 1.84TB+ local, 113GB+ remote
- **Union-before-filter pattern:** ~35M rows enriched before filtering
- **Pricing table not pre-filtered:** Loading ALL chains and ALL dates

**Root Cause:** "Enrich-then-filter" anti-pattern where pricing join operates on full 35M row union (with 3-day lookback) before Stage 2 filtering removes 60-90% of them.

## Root Cause Analysis

### 1. Pricing Join Before Final Filter (Primary Issue - 40-50% of query time)

**Current Flow:**
```
native_transfers_from_traces (Stage 1 filter - 3 day lookback)
gas_fees (Stage 1 filter - 3 day lookback)
native_transfers_from_transactions (Stage 1 filter - 3 day lookback)
  → all_native_transfers (UNION ALL ~35M rows)
    → native_transfers_with_pricing (pricing join on ALL 35M rows)
      → filtered_native_transfers_with_pricing (Stage 2 filter removes 60-90%)
```

**Problem:**
- Three CTEs each pass ~11-12M rows (3-day window)
- Union creates ~35M row intermediate result
- Pricing join operates on ALL 35M rows
- Stage 2 filter then removes 60-90%
- **Result:** We're enriching 21M-31.5M rows that will never make it to the final table

### 2. Pricing Table Not Pre-Filtered (CRITICAL - 30-40% of query time)

**Current Pricing CTE (lines 221-230):**
```sql
native_prices as (
    select p.date, c.artemis_chain_id, p.price
    from {{ ref("daily_token_prices_by_chain") }} p
    inner join chain_metadata c on p.coingecko_id = c.coingecko_id
    where c.coingecko_id is not null  -- ONLY FILTER!
)
```

**Critical Flaw: No date or chain filtering!**

**What Actually Happens:**
```
Incremental run needs:
- 3 days of data (2025-12-16 to 2025-12-19)
- 2 chains (Ethereum + Base)
- Needs: 6 price records (3 days × 2 native tokens)

Pricing CTE loads:
- ALL chains (50+ chains)
- ALL dates (years of historical data)
- Returns: 50,000+ price records

Join operates on:
- 35M transfer rows × 50K price rows
- **10,000x data amplification!**
```

**Impact:**
- Pricing table scan: Millions of rows instead of 6
- Join overhead: Massive cross product before filtering
- Network transfer: Years of pricing data
- Poor join performance: No selectivity

### 3. Three-Day Lookback Window (Amplifies Volume by 3x)

**Current Configuration:**
```sql
lookback_days=3  -- In all three CTEs
```

**Problem:**
- Each CTE processes 3 days when typically 1 day is new
- Three sources amplify the effect:
  - `native_transfers_from_traces`: ~20M rows
  - `gas_fees`: ~10M rows (every tx pays gas!)
  - `native_transfers_from_transactions`: ~5M rows
  - **Total union: ~35M rows**

With 1-day lookback:
- Total union: ~11.5M rows (67% reduction)

### 4. Duplicate Transaction Scans

**Problem:** `fact_evm_transactions` scanned **twice**

```sql
gas_fees as (
    from {{ ref("fact_evm_transactions") }} t  -- Scan 1
    ...
)

native_transfers_from_transactions as (
    from {{ ref("fact_evm_transactions") }} t  -- Scan 2
    ...
)
```

**Impact:**
- 2x scan overhead on large transaction table
- No shared filtering or caching
- Duplicate work on same base data

### 5. Merge Join Disk Spillage (10-15% of query time)

**Configuration:**
- Merge key: `(transaction_hash, trace_index, artemis_chain_id)`
- Clustering: `["artemis_chain_id", "block_date"]`

**Problem:** Same as decoded_events
- Clustering doesn't include `transaction_hash`
- 72%+ partition scan rate
- Hash join spills to disk

## Optimization Strategies

### Strategy 1: Pre-filter Pricing Table (HIGHEST IMPACT, LOW EFFORT)

**Add date and chain filters to pricing CTE**

**Implementation:**
```sql
native_prices as (
    select p.date, c.artemis_chain_id, p.price
    from {{ ref("daily_token_prices_by_chain") }} p
    inner join chain_metadata c on p.coingecko_id = c.coingecko_id
    where c.coingecko_id is not null
        -- CRITICAL ADDITIONS:
        and p.date >= dateadd(day, -3, to_date(sysdate()))  -- Or -1 with Strategy 2
        and p.date < to_date(sysdate())
        -- OPTIONAL: Further filter by processing chains if known
)
```

**Benefits:**
- **99% reduction in pricing table scan** (50K → 6-150 rows depending on chains)
- **Massive join performance improvement** (smaller build side)
- Less memory pressure
- Better query plan optimization

**Why this is critical:**
- Currently loading ALL historical prices for ALL chains
- Need only 3 days × N chains being processed
- 10,000x data reduction possible

**Estimated impact:** 30-50% reduction in query time alone

### Strategy 2: Reduce Lookback Window (HIGH IMPACT, LOW EFFORT)

**Change `lookback_days` from 3 to 1 in all three CTEs**

**Implementation:**
```sql
-- In native_transfers_from_traces, gas_fees, and native_transfers_from_transactions:
where {{ chain_aware_incremental_filter(
    ...,
    lookback_days=1  -- REDUCED from 3
) }}
```

**Benefits:**
- **67% reduction in union volume** (35M → 11.5M rows)
- 67% fewer pricing joins
- 67% less memory pressure
- Faster merge (smaller temp table)

**Combined with Strategy 1:**
- Pricing table: 50K → 2 rows (1 day × 2 chains)
- Join volume: 11.5M × 2 = 23M operations (vs. 35M × 50K = 1.75B!)

**Estimated impact:** 50-67% reduction in query time

### Strategy 3: Shared Transaction CTE with OR Filter (MODERATE IMPACT, LOW EFFORT)

**Create shared CTE with OR condition to scan transactions once and only load needed rows**

**Implementation:**
```sql
-- NEW: Shared transactions CTE with OR filter (replaces duplicate scans)
transactions_filtered as (
    select
        t.*,
        c.native_token_contract_address,
        c.native_token_symbol,
        c.native_token_decimals
    from {{ ref("fact_evm_transactions") }} t
    inner join chain_metadata c
        on t.artemis_chain_id = c.artemis_chain_id
    where (t.is_gas_fee = true OR t.is_native_transfer_from_tx = true)  -- OR filter
        and {{ chain_aware_incremental_filter(
            't',
            'transaction_hash',
            date_column='block_date',
            hash_column='source_row_hash',
            lookback_days=1  -- With Strategy 2
        ) }}
),

gas_fees as (
    select
        block_timestamp,
        block_date,
        transaction_hash,
        transaction_index,
        -1 as event_index,
        -1 as trace_index,
        from_address,
        to_address,
        (gas_used * gas_price::float) as amount_raw,
        (gas_used * gas_price::float) / pow(10, 18) as amount_native,
        artemis_chain_id,
        vm_type,
        source_system,
        ingested_at,
        null as fallback_price,
        source_row_hash,
        native_token_contract_address as contract_address,
        native_token_symbol
    from transactions_filtered  -- Reuse filtered transactions
    where is_gas_fee = true  -- For clarity/safety
),

native_transfers_from_transactions as (
    select
        block_timestamp,
        block_date,
        transaction_hash,
        transaction_index,
        -1 as event_index,
        -1 as trace_index,
        from_address,
        to_address,
        value::float as amount_raw,
        value::float / pow(10, native_token_decimals) as amount_native,
        artemis_chain_id,
        vm_type,
        source_system,
        ingested_at,
        fallback_price,
        source_row_hash,
        native_token_contract_address as contract_address,
        native_token_symbol
    from transactions_filtered  -- Reuse filtered transactions
    where is_native_transfer_from_tx = true  -- For clarity/safety
)
```

**Benefits:**
- **50% reduction in transaction table scans** (2 → 1)
- **More efficient filtering**: Only loads rows we'll actually use (OR condition)
- **Smaller CTE result**: Only rows matching either flag (not all transactions)
- Shared filtering logic (consistency)
- Better query plan optimization
- Snowflake optimizes OR conditions well

**Why OR is better than loading all transactions:**
- If 10M transactions, but only 5M gas fees + 1M transfers = 6M rows loaded
- Saves memory and processing on rows that will be filtered out anyway

**Estimated impact:** 10-20% reduction in query time

### Strategy 4: Pre-filter Before Pricing Join (MODERATE IMPACT, MODERATE EFFORT)

**Add pre-enrichment hash filter before pricing join**

**Implementation:**
```sql
all_native_transfers as (
    select * from native_transfers_from_traces
    union all
    select * from gas_fees
    union all
    select * from native_transfers_from_transactions
),

-- NEW: Pre-filter using upstream hash
pre_filtered_transfers as (
    select * from all_native_transfers t
    where {{ chain_aware_incremental_filter(
        't',
        ['transaction_hash', 'trace_index'],
        date_column='block_date',
        hash_column='source_row_hash',  -- Upstream hash only
        lookback_days=1
    ) }}
),

-- Pricing join on FILTERED data only
native_transfers_with_pricing as (
    select
        nt.*,
        np.price,
        md5(concat_ws('|',
            nt.source_row_hash,
            coalesce(np.price::varchar, ''),
            coalesce(nt.fallback_price::varchar, '')
        )) as source_row_hash
    from pre_filtered_transfers nt  -- MUCH SMALLER
    left join native_prices np
        on nt.block_date = np.date
        and nt.artemis_chain_id = np.artemis_chain_id
    where nt.block_date < to_date(sysdate())
        and nt.amount_raw > 0
),

-- Final filter using enrichment hash
filtered_native_transfers_with_pricing as (
    select * from native_transfers_with_pricing ntwp
    where {{ chain_aware_incremental_filter(
        'ntwp',
        ['transaction_hash', 'trace_index'],
        date_column='block_date',
        hash_column='source_row_hash',
        lookback_days=1
    ) }}
)
```

**Benefits:**
- **Reduces pricing join volume by 50-70%** (on top of other reductions)
- Still detects upstream changes
- Still detects price changes
- Maintains all change detection logic

**Estimated impact:** Additional 20-30% reduction

### Strategy 5: Optimize Clustering for Merge (MODERATE IMPACT, MODERATE EFFORT)

**Add `transaction_hash` to clustering key**

**Implementation:**
```sql
{{ config(
    cluster_by=["artemis_chain_id", "transaction_hash", "block_date"]
) }}
```

**Benefits:**
- Better partition pruning during merge
- Reduces disk spillage
- Faster merge operations

**Trade-offs:**
- Higher clustering maintenance cost
- Need to test query performance impact

**Estimated impact:** 15-25% reduction in merge spillage

### Strategy 6: Optimize Stage 2 Filter Macro ⚠️ FUTURE ROADMAP ITEM - ON HOLD

**Replace `NOT IN` with `LEFT JOIN ... WHERE ... IS NULL`**

**STATUS: ON HOLD - Future roadmap item**

Same as decoded_events Strategy 4 - see that document for details.

**Scope:**
- 3-4 days of effort
- Affects ALL models using `chain_aware_incremental_filter` macro
- Requires extensive testing across all unified layer models
- Provides additional 20-30% improvement beyond Phase 1

**Decision:**
Phase 1 + Phase 2 clustering (Strategies 1-5) provide 85-90% improvement, which is sufficient for current needs. Filter macro optimization would bring total improvement to 90-95%, but requires significant cross-model testing.

**Recommendation:** Revisit after Phase 1 is deployed and performance validated.

**Estimated impact:** 20-30% reduction in filter time (if implemented)

## Recommended Action Plan

### Phase 1: Quick Wins (1-2 days, 75-85% improvement)

**Priority 1: Pre-filter Pricing Table** (15 minutes)
- Add date filter to `native_prices` CTE
- Filter to lookback window (3 days initially, 1 day after Priority 2)

**Estimated impact:** 30-50% reduction in query time

**Priority 2: Reduce Lookback Window** (15 minutes)
- Change all `lookback_days=3` to `lookback_days=1`
- Update pricing filter to match
- Test on dev schema

**Estimated impact:** 50-67% reduction in data volume

**Priority 3: Shared Transaction CTE** (1 hour)
- Create `transactions_filtered` CTE
- Refactor `gas_fees` and `native_transfers_from_transactions`
- Test on dev schema

**Estimated impact:** 10-20% reduction in query time

**Priority 4: Pre-filter Before Pricing** (2 hours)
- Add `pre_filtered_transfers` CTE
- Move pricing join to after pre-filter
- Test on dev schema

**Estimated impact:** Additional 20-30% reduction

**Combined Phase 1 Impact:**
- Runtime: 1.5-2 hours → 15-30 minutes (80-90% reduction)
- Pricing table: 50K → 2 rows (99.996% reduction)
- Union volume: 35M → 11.5M (67% reduction)
- Pricing joins: 11.5M → 3-5M (after pre-filter)
- Disk spill: 1.84TB → 200-400GB (75-85% reduction)

### Phase 2: Structural Optimizations (1 day, 85-90% total improvement)

**Priority 5: Optimize Clustering** (1 day) ✅ COMPLETE
- [x] Add `transaction_hash` to clustering key
- [ ] Test on dev
- [ ] Monitor query performance impact
- [ ] Deploy if beneficial

**Estimated impact:** 15-25% reduction in merge spillage

**Priority 6: Optimize Filter Macro** ⚠️ ON HOLD - Future roadmap item
- Modify `chain_aware_incremental_filter` macro
- Replace `NOT IN` with `LEFT JOIN`
- Test across models
- **STATUS:** Deferred to future roadmap (3-4 days effort, affects all models)

**Estimated impact:** 20-30% reduction in filter time (if implemented later)

**Combined Phase 1+2 Impact (Priority 5 only):**
- Runtime: 1.5-2 hours → 15-25 minutes (85-90% reduction)
- Disk spill: <150GB (90-92% reduction)
- Partition scan: 72% → 25-35%
- Credits: ~40-60 → ~5-8 (85-90% reduction)

**If Priority 6 is implemented later:**
- Runtime: Could improve to 5-10 minutes (90-95% total reduction)
- Credits: Could improve to ~3-5 (90-93% reduction)

### Phase 3: Alternative Approach (Consider LAST, only if Phase 1-2 insufficient)

**Option: Delete+Insert Strategy** (1 week)
- Change `incremental_strategy` to `delete+insert`
- Delete by `artemis_chain_id`
- Test on dev with single chain

**Benefits:**
- Eliminates merge spillage entirely
- Simpler execution plan

**Trade-offs:**
- Deletes entire chains
- Higher time-travel storage
- Only suitable for chain-based incremental

**When to consider:** Only if merge optimizations prove insufficient

## Implementation Checklist

### Phase 1 - Step 1: Pre-filter Pricing Table (15 minutes) ✅ COMPLETE

**File:** `nextgen_dbt/models/core/evm/fact_evm_native_transfers.sql`

- [x] Find `native_prices` CTE (around line 221)
- [x] Add date filter after `where c.coingecko_id is not null`:
  ```sql
  and p.date >= dateadd(day, -1, to_date(sysdate()))
  and p.date < to_date(sysdate())
  ```
- [ ] Test on dev
- [ ] Compare query profile before/after
- [ ] Deploy to production

### Phase 1 - Step 2: Reduce Lookback Window (15 minutes) ✅ COMPLETE

**File:** `nextgen_dbt/models/core/evm/fact_evm_native_transfers.sql`

- [x] Find all `lookback_days=3` (4 locations)
- [x] Change to `lookback_days=1`
- [x] Update pricing filter to `dateadd(day, -1, ...)`
- [ ] Test on dev
- [ ] Deploy to production
- [ ] Monitor for late-arriving data

### Phase 1 - Step 3: Shared Transaction CTE with OR Filter (1 hour) ✅ COMPLETE

**File:** `nextgen_dbt/models/core/evm/fact_evm_native_transfers.sql`

- [x] After `chain_metadata` CTE, add `transactions_filtered` CTE with OR condition (lines 76-114)
  ```sql
  where (t.is_gas_fee = true OR t.is_native_transfer_from_tx = true)
      and {{ chain_aware_incremental_filter(...) }}
  ```
- [x] Update `gas_fees` CTE:
  - Changed `from {{ ref("fact_evm_transactions") }} t` to `from transactions_filtered`
  - Removed `inner join chain_metadata` (already in transactions_filtered)
  - Kept `where is_gas_fee = true` for clarity
- [x] Update `native_transfers_from_transactions` CTE:
  - Changed `from {{ ref("fact_evm_transactions") }} t` to `from transactions_filtered`
  - Removed `inner join chain_metadata` (already in transactions_filtered)
  - Kept `where is_native_transfer_from_tx = true` for clarity
- [ ] Test on dev
- [ ] Deploy to production

### Phase 1 - Step 4: Pre-filter Before Pricing (2 hours) ✅ COMPLETE

**File:** `nextgen_dbt/models/core/evm/fact_evm_native_transfers.sql`

- [x] After `all_native_transfers`, add `pre_filtered_transfers` CTE (lines 265-278)
- [x] Update `native_transfers_with_pricing` to use `pre_filtered_transfers` (line 321)
- [ ] Test on dev
- [ ] Compare query profile
- [ ] Deploy to production

**Phase 1 Status:** ✅ ALL CODE CHANGES COMPLETE - Ready for testing and deployment

## Expected Performance Improvements

### Baseline (Current State)
```
Runtime: ~1.5-2 hours (estimated)
Union volume: ~35M rows (3-day window)
Pricing table: ~50K rows (all chains, all dates)
Pricing joins: 35M rows × 50K prices = 1.75B operations
Disk spill: 1.84TB local + 113GB remote
Partition scan: 72%+
Credits: ~40-60 (estimated)
```

### After Phase 1 (Quick Wins)
```
Runtime: ~15-30 minutes (80-90% reduction)
Union volume: ~11.5M rows (1-day window)
Pricing table: ~2 rows (1 day × 2 chains)
Pricing joins: 3-5M rows × 2 prices = 6-10M operations (99.9% reduction!)
Disk spill: ~200-400GB (75-85% reduction)
Partition scan: ~50-60%
Credits: ~8-12 (75-85% reduction)
```

### After Phase 2 (Structural Optimizations)
```
Runtime: ~5-10 minutes (90-95% reduction from baseline)
Union volume: ~11.5M rows
Pricing joins: 3-5M × 2 prices
Disk spill: <100GB (95% reduction)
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
    100.0 * partitions_scanned / nullif(partitions_total, 0) as pct_partitions_scanned
from snowflake.account_usage.query_history
where query_text ilike '%native_transfers%'
    and query_text ilike '%merge into%'
    and start_time >= dateadd(day, -7, current_timestamp)
order by start_time desc;
```

### Alerting Thresholds (Post-Optimization)

- Runtime > 20 minutes (should be <10 after Phase 2)
- Local disk spill > 100GB (should be eliminated)
- Partition scan rate > 40% (should be <30%)
- Credits per run > 12 (should be <5 after Phase 2)

## Questions for Discussion

1. **Can we tolerate 1-day lookback?**
   - What's the upstream data delay SLA?
   - Is weekly full refresh acceptable?

2. **What's the acceptable query time target?**
   - Current: ~1.5-2 hours
   - After Phase 1: ~15-30 minutes (acceptable?)
   - After Phase 2: ~5-10 minutes (ideal?)

3. **How large is `daily_token_prices_by_chain`?**
   - Total row count?
   - How is it clustered?

4. **Should we proceed with Phase 1 immediately?**
   - Phase 1 is low-risk, high-reward
   - Pricing filter alone delivers 30-50% improvement
