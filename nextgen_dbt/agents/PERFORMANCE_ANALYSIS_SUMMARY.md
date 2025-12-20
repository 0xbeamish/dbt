# Performance Analysis Summary: Core EVM Models

## Overview

Two models in the `core.evm` layer are experiencing severe performance issues:
1. **`fact_evm_decoded_events`** - Most severe (3.4B Python UDF invocations)
2. **`fact_evm_native_transfers`** - Similar pattern with pricing join overhead

Both models suffer from the same root cause: **"Enrich-then-filter" anti-pattern** where expensive operations (Python UDF / pricing join) happen before final filtering removes 60-90% of rows.

## Key Metrics

### fact_evm_decoded_events
- **Runtime:** ~1.5-2 hours
- **Python UDF invocations:** 3.4 billion total
- **Data volume:** ~35M rows processed through UDF (3-day lookback)
- **Disk spill:** 1.84TB local + 113GB remote
- **Network transfer:** 5.93TB (to/from Python processes)
- **Partition scan:** 72% (poor clustering effectiveness)
- **Query time breakdown:**
  - Filter [6]: 42.5%
  - Aggregate [11]: 29.9%
  - UDF overhead: Dominates remaining time

### fact_evm_native_transfers
- **Runtime:** ~1.5-2 hours (estimated)
- **Data volume:** ~35M rows through pricing join (3-day lookback)
- **Pricing table:** Loading 50K+ rows (ALL chains, ALL dates)
- **Pricing joins:** 1.75B operations (35M × 50K)
- **Disk spill:** 1.84TB+ local, 113GB+ remote
- **Critical issue:** Pricing table not pre-filtered by date

## Root Cause: Two-Stage Filtering Pattern

Both models use an inefficient **two-stage filtering pattern**:

### Current Pattern (Inefficient)
```
Stage 1: Filter upstream (efficient) - 3 day lookback
  ↓ ~35M rows
Stage 2: Expensive enrichment (UDF/pricing join) - ALL rows
  ↓ ~35M rows enriched
Stage 3: Filter using enrichment hash (expensive NOT IN)
  ↓ ~3-10M rows (60-90% filtered out)
```

### Problem
- **Expensive operations happen before final filter**
- **3-day lookback** amplifies data volume by 3x
- Rows that will be filtered out still get processed
- Creates 50-70% waste in typical incremental runs
- **For native_transfers:** Pricing table loads ALL dates/chains (10,000x amplification)

## Solution: Three-Stage Filtering Pattern + Pre-filtering

### Proposed Pattern (Efficient)
```
Stage 1: Filter upstream (unchanged) - 1 day lookback
  ↓ ~11.5M rows (67% reduction)
Stage 2: Pre-filter using upstream hash (NEW)
  ↓ ~3-5M rows (70-85% reduction total)
Stage 3: Expensive enrichment (UDF/pricing join) - ONLY pre-filtered rows
  ↓ ~3-5M rows enriched
Stage 4: Filter using enrichment hash (unchanged)
  ↓ Final result
```

### Additional Critical Fix for native_transfers
- **Pre-filter pricing table by date:** 50K rows → 2-6 rows (99.99% reduction)
- **Shared transaction CTE with OR filter:** Eliminate duplicate scans + only load needed rows

### Benefits
- **Reduces expensive operations by 70-90%**
- **Maintains enrichment change detection**
- **Preserves chain-aware logic**
- **Simple, low-risk implementation**

## Implementation Strategy

### Phase 1: Quick Wins (1-2 days, 75-90% improvement)

#### decoded_events
1. **Reduce Lookback Window** (15 min) - Change 3 days → 1 day
   - **Impact:** 67% reduction in data volume
2. **Pre-filter Before UDF** (4 hours) - Add pre-enrichment hash filter
   - **Impact:** Additional 30-50% reduction in UDF calls
   - **Combined:** 75-85% query time reduction

#### native_transfers
1. **Pre-filter Pricing Table** (15 min) - Add date filter to pricing CTE
   - **Impact:** 30-50% reduction alone (99.99% pricing data reduction)
2. **Reduce Lookback Window** (15 min) - Change 3 days → 1 day
   - **Impact:** 67% reduction in union volume
3. **Shared Transaction CTE with OR Filter** (1 hour) - Eliminate duplicate scans + only load needed rows
   - **Impact:** 10-20% reduction
4. **Pre-filter Before Pricing** (2 hours) - Add pre-enrichment hash filter
   - **Impact:** Additional 20-30% reduction
   - **Combined:** 80-90% query time reduction

### Phase 2: Structural Optimizations (1 week, 90-95% total improvement)

#### Both models
1. **Optimize Clustering** (1 day) - Add `transaction_hash` to clustering key
   - **Impact:** 15-25% reduction in merge spillage
2. **Optimize Filter Macro** (3-4 days) - Replace `NOT IN` with `LEFT JOIN`
   - **Impact:** 20-30% reduction in filter time

### Phase 3: Alternative Approach (LAST RESORT, only if Phase 1-2 insufficient)

#### Delete+Insert Strategy (1 week per model)
- Change `incremental_strategy` from `merge` to `delete+insert`
- Delete by `artemis_chain_id` (entire chains)
- **Benefits:** Eliminates merge spillage entirely, simpler execution
- **Trade-offs:** Higher time-travel storage, only suitable for chain-based incremental
- **When to use:** Only if merge optimizations prove insufficient

## Expected Performance Improvements

### decoded_events

**Baseline (Current State):**
```
Runtime: ~1.5-2 hours
UDF calls: 3.4B total, 35M rows decoded
Disk spill: 1.84TB local + 113GB remote
Credits: ~40-60
```

**After Phase 1:**
```
Runtime: ~20-30 minutes (75-85% reduction)
UDF calls: ~500M-1B total, 3-5M rows decoded (90% reduction)
Disk spill: ~300-500GB (70-75% reduction)
Credits: ~10-15
```

**After Phase 2:**
```
Runtime: ~5-15 minutes (90-95% reduction)
UDF calls: ~3-5M rows decoded
Disk spill: <100GB (95% reduction)
Credits: ~3-5
```

### native_transfers

**Baseline (Current State):**
```
Runtime: ~1.5-2 hours
Union volume: 35M rows
Pricing table: 50K rows (all chains/dates)
Pricing joins: 1.75B operations (35M × 50K)
Disk spill: 1.84TB+ local + 113GB+ remote
Credits: ~40-60
```

**After Phase 1:**
```
Runtime: ~15-30 minutes (80-90% reduction)
Union volume: 11.5M rows
Pricing table: 2 rows (1 day × 2 chains - 99.996% reduction!)
Pricing joins: 6-10M operations (99.9% reduction!)
Disk spill: ~200-400GB (75-85% reduction)
Credits: ~8-12
```

**After Phase 2:**
```
Runtime: ~5-10 minutes (90-95% reduction)
Pricing joins: 6-10M operations
Disk spill: <100GB (95% reduction)
Credits: ~3-5
```

## Implementation Priorities

### HIGHEST PRIORITY (Immediate - 1-2 days)

**decoded_events:** ✅ PHASE 1+2 COMPLETE (Code ready for testing)
1. ✅ Reduce lookback window (15 min) - DONE
2. ✅ Pre-filter before UDF (4 hours) - DONE
3. ✅ Optimize clustering (1 day) - DONE
   - **Status:** All code changes complete, ready for dev testing
   - **Expected:** 85-90% query time reduction

**native_transfers:** ✅ PHASE 1+2 COMPLETE (Code ready for testing)
1. ✅ **Pre-filter pricing table** (15 min) - DONE
2. ✅ Reduce lookback window (15 min) - DONE
3. ✅ Shared transaction CTE with OR filter (1 hour) - DONE
4. ✅ Pre-filter before pricing (2 hours) - DONE
   - **Status:** All code changes complete, ready for dev testing
   - **Expected:** 80-90% query time reduction

### MEDIUM PRIORITY (1 week)

**Both models:**
1. ✅ Optimize clustering - DONE (code ready for testing)
   - native_transfers: Added `transaction_hash` to clustering key
   - decoded_events: Added `transaction_hash` to clustering key

2. ⚠️ Optimize filter macro - **ON HOLD** (Future roadmap item)
   - 3-4 days effort, affects all models using `chain_aware_incremental_filter`
   - Provides additional 20-30% improvement (85-90% → 90-95%)
   - Deferred until Phase 1+2 validated in production
   - Status: Flagged for future consideration

### LOW PRIORITY (Only if needed)

**Both models:**
1. Delete+insert strategy (1 week each)
   - Consider ONLY if Phase 1-2 don't achieve targets
   - Requires team discussion on trade-offs

## Key Differences Between Models

| Aspect | decoded_events | native_transfers |
|--------|---------------|------------------|
| **Main bottleneck** | Python UDF (3.4B calls) | Pricing join (1.75B operations) |
| **Critical fix** | Pre-filter before UDF | **Pre-filter pricing table by date** |
| **Secondary fix** | Reduce lookback window | Shared transaction CTE |
| **Data flow** | Single source + UDF | Three sources + union + pricing |
| **Severity** | More severe (UDF >> join) | Severe but easier to fix |
| **Expected improvement** | 90-95% after full optimization | 90-95% after full optimization |

## Critical Insight: Pricing Table Pre-filtering

**For native_transfers, this is the SINGLE BIGGEST WIN:**

```sql
-- Current (BROKEN):
native_prices as (
    select p.date, c.artemis_chain_id, p.price
    from {{ ref("daily_token_prices_by_chain") }} p
    inner join chain_metadata c on p.coingecko_id = c.coingecko_id
    where c.coingecko_id is not null  -- ONLY FILTER!
)

-- Fixed (ADD 2 LINES):
native_prices as (
    select p.date, c.artemis_chain_id, p.price
    from {{ ref("daily_token_prices_by_chain") }} p
    inner join chain_metadata c on p.coingecko_id = c.coingecko_id
    where c.coingecko_id is not null
        and p.date >= dateadd(day, -3, to_date(sysdate()))  -- ADD THIS
        and p.date < to_date(sysdate())                     -- AND THIS
)
```

**Impact:** 50,000 rows → 6 rows = 99.988% reduction = 30-50% query time reduction!

## Implementation Considerations

### 1. Lookback Window Reduction
- **Trade-off:** Late-arriving data (>1 day) will be missed
- **Mitigation:** Run weekly full refresh to catch stragglers
- **Risk:** Low (easily revertible)

### 2. Pre-enrichment Hash Filtering
- **Trade-off:** Additional hash computation vs. reduced UDF/pricing overhead
- **Net benefit:** Strongly positive (hash is 1000x faster than UDF/pricing join)
- **Risk:** Low (doesn't change logic, just adds filtering)

### 3. Clustering Optimization
- **Trade-off:** Higher clustering maintenance cost vs. better merge performance
- **Risk:** Moderate (may affect query performance)
- **Approach:** Test on dev first, monitor carefully

### 4. Filter Macro Optimization ⚠️ ON HOLD
- **Status:** Deferred to future roadmap
- **Trade-off:** Macro refactoring affects all models
- **Risk:** Moderate (requires extensive testing)
- **Effort:** 3-4 days
- **Decision:** Phase 1+2 (without macro changes) provides 85-90% improvement, sufficient for current needs
- **Future approach:** Revisit after Phase 1+2 validated, then gradual rollout with thorough testing

### 5. Change Detection Preserved
- **Upstream changes:** Detected by pre-enrichment hash
- **Enrichment changes:** Detected by final enrichment hash
- **No loss:** All change detection mechanisms maintained

### 6. Chain-Aware Logic Preserved
- **New chains:** Still get full load (no hash check)
- **Existing chains:** Use hash-based incremental
- **No change:** Chain-aware behavior unchanged

## Monitoring and Success Metrics

### Key Metrics to Track

```sql
-- Track performance over time
select
    date_trunc('day', start_time) as run_date,
    query_text like '%decoded_events%' as is_decoded_events,
    query_text like '%native_transfers%' as is_native_transfers,
    avg(total_elapsed_time) / 1000 / 60 as avg_runtime_minutes,
    avg(bytes_spilled_to_local_storage) / pow(1024, 3) as avg_gb_spilled_local,
    avg(partitions_scanned::float / nullif(partitions_total, 0)) * 100 as avg_pct_partitions
from snowflake.account_usage.query_history
where query_text ilike '%merge into%'
    and (query_text ilike '%decoded_events%' or query_text ilike '%native_transfers%')
    and start_time >= dateadd(day, -30, current_timestamp)
group by run_date, is_decoded_events, is_native_transfers
order by run_date desc;
```

### Alerting Thresholds (Post-Phase 1)

**decoded_events:**
- Runtime > 45 minutes (should be 20-30 after Phase 1)
- Disk spill > 500GB (should be 300-500 after Phase 1)
- Partition scan > 70% (should be 50-60 after Phase 1)

**native_transfers:**
- Runtime > 45 minutes (should be 15-30 after Phase 1)
- Disk spill > 500GB (should be 200-400 after Phase 1)
- Partition scan > 70% (should be 50-60 after Phase 1)

### Alerting Thresholds (Post-Phase 2 - Clustering Only)

**Both models:**
- Runtime > 30 minutes (should be 15-25 after Phase 2)
- Disk spill > 200GB (should be <150 after Phase 2)
- Partition scan > 40% (should be 25-35 after Phase 2)
- Credits per run > 12 (should be 5-8 after Phase 2)

**Note:** If filter macro optimization is implemented later, thresholds would improve further:
- Runtime: 5-15 minutes
- Disk spill: <100GB
- Partition scan: 20-30%
- Credits: 3-5 per run

## Questions for Discussion

1. **Can we tolerate 1-day lookback?**
   - What's the upstream data delay SLA?
   - Is weekly full refresh acceptable for catching late data?

2. **What's the acceptable query time target?**
   - Current: ~1.5-2 hours
   - After Phase 1: ~15-30 minutes (acceptable?)
   - After Phase 2: ~5-15 minutes (ideal?)

3. **Dimension/pricing update frequency?**
   - How often does `dim_events_silver` update?
   - How often do prices change?
   - What triggers large reprocessing?

4. **Should we proceed with Phase 1 immediately?**
   - Phase 1 is low-risk, high-reward
   - All changes are easily revertible
   - **For native_transfers:** Pricing filter alone is 30-50% improvement with 2-line change

5. **Warehouse sizing during implementation?**
   - Current: `NEXT_GEN_XL`
   - Temporary upgrade to 2XL/4XL while testing optimizations?
   - Trade-off: Faster iterations vs. higher cost

## Next Steps

### Immediate (Ready for Testing) ✅ BOTH MODELS COMPLETE

1. **Test native_transfers optimizations on dev environment:**
   - ✅ Phase 1 (all 4 priorities) - CODE COMPLETE
   - ✅ Phase 2 clustering optimization - CODE COMPLETE
   - [ ] Run on dev schema and capture baseline vs. optimized metrics
   - [ ] Validate expected 85-90% improvement
   - [ ] Compare query profiles before/after
   - [ ] Deploy to production if tests pass

2. **Test decoded_events optimizations on dev environment:**
   - ✅ Phase 1 (both priorities) - CODE COMPLETE
   - ✅ Phase 2 clustering optimization - CODE COMPLETE
   - [ ] Run on dev schema and capture baseline vs. optimized metrics
   - [ ] Validate expected 85-90% improvement
   - [ ] Compare query profiles before/after (especially UDF invocation count)
   - [ ] Deploy to production if tests pass

3. **Monitor production performance (after deployment):**
   - [ ] Set up alerting per thresholds in Monitoring section
   - [ ] Track key metrics: runtime, disk spill, partition scan rate, credits
   - [ ] Monitor for late-arriving data (1-day lookback trade-off)
   - [ ] Validate 85-90% improvement sustained over time

### Future Roadmap (After Phase 1+2 Validated)

5. **⚠️ Filter macro optimization (ON HOLD):**
   - Revisit only if Phase 1+2 don't meet performance targets
   - 3-4 days effort, affects all models
   - Would provide additional 20-30% improvement (85-90% → 90-95%)
   - Requires extensive cross-model testing

6. **Consider Phase 3 only if absolutely necessary:**
   - Team discussion on delete+insert trade-offs
   - Test on dev environment first
   - Measure storage impact
   - Only if merge strategy proves insufficient

## Related Documents

- **`PERFORMANCE_ANALYSIS_DECODED_EVENTS.md`** - Detailed analysis and implementation guide for decoded_events
- **`PERFORMANCE_ANALYSIS_NATIVE_TRANSFERS.md`** - Detailed analysis and implementation guide for native_transfers
- **`PERFORMANCE_TUNING.md`** - General performance tuning strategies and monitoring
