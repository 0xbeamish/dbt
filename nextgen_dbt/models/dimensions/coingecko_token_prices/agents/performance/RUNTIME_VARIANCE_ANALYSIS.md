# Runtime Variance Analysis: Identical Array Sizes

## Query Results Analysis

**Array Size Statistics** (from latest extraction_date):
- **AVG_PRICES_SIZE**: 688.903142 elements per token
- **AVG_MARKET_CAPS_SIZE**: 688.903090 elements per token  
- **AVG_VOLUMES_SIZE**: 688.903142 elements per token
- **TOTAL_PRICES_ELEMENTS**: 13,243,474 elements
- **TOTAL_MARKET_CAPS_ELEMENTS**: 13,243,473 elements
- **TOTAL_VOLUMES_ELEMENTS**: 13,243,474 elements

**Key Finding**: Arrays are **nearly identical in size** (within 0.0001% difference).

**Conclusion**: Array size differences are **NOT** the cause of runtime variance.

---

## What Explains Runtime Variance?

Since arrays are identical in size, variance must come from **execution factors**, not data characteristics.

### 1. **Query Execution Order & Cache Warming** (Most Likely)

**Hypothesis**: First query warms Snowflake's cache, subsequent queries benefit.

**How It Works**:
1. **First query** (e.g., `raw_coingecko_token_prices`):
   - Reads source table from storage (cold read)
   - Parses JSON (CPU-intensive)
   - Writes to target table
   - **Time**: ~17-20 minutes (baseline)

2. **Second query** (e.g., `raw_coingecko_token_market_caps`):
   - Source table may be partially cached (warm read)
   - JSON parsing still required (but metadata cached)
   - Writes to different target table
   - **Time**: Could be faster OR slower depending on:
     - Cache hit rate
     - Warehouse availability
     - Concurrent queries

3. **Third query** (e.g., `raw_coingecko_token_volumes`):
   - Source table likely cached (hot read)
   - JSON parsing still required
   - **Time**: Could be fastest (cache benefits)

**Why This Matters**:
- **Cache benefits**: Subsequent queries may read source table faster
- **Cache misses**: If cache is evicted, subsequent queries are slower
- **Metadata caching**: Table metadata cached after first query

**Evidence**:
- If prices ran first: 17 minutes (cold)
- If market_caps ran second: 34 minutes (could be cache miss + resource contention)
- If volumes ran third: 17 minutes (could be cache hit)

---

### 2. **Concurrent Execution & Resource Contention** (Very Likely)

**Hypothesis**: If models run in parallel, they compete for warehouse resources.

**How It Works**:
- **NEXT_GEN_XL warehouse**: Shared resources across all queries
- **Parallel execution**: All three models running simultaneously
- **Resource contention**: CPU, memory, I/O bandwidth shared

**Impact**:
- **First query**: Gets full warehouse resources → Fast
- **Second query**: Shares resources with first → Slower
- **Third query**: Shares resources with both → Slowest

**Why Market Caps Might Be Slowest**:
- If it runs in the middle of parallel execution
- Gets "squeezed" between other queries
- Warehouse may queue or throttle it

**Evidence**:
- If all three run simultaneously:
  - Prices: 17 minutes (started first, got resources)
  - Market caps: 34 minutes (started second, resource contention)
  - Volumes: 17 minutes (started third, but prices finished, so more resources available)

---

### 3. **Target Table State Differences** (Likely for Incremental)

**Hypothesis**: Different target table sizes affect MERGE operation performance.

**How It Works**:
- **Incremental MERGE**: Performance depends on target table size
- **First run**: Target table is empty → Fast MERGE
- **Subsequent runs**: Target table has data → Slower MERGE (must scan existing rows)

**Impact**:
- **Empty target table**: MERGE is fast (no existing rows to check)
- **Populated target table**: MERGE is slower (must scan existing rows for conflicts)
- **Clustering effectiveness**: Better clustering = faster MERGE

**Why This Matters**:
- If models run at different times, target table states differ
- If one model's target table is larger, MERGE is slower
- Clustering by `["extraction_date", "coingecko_id"]` helps, but not perfect

**Example**:
- Prices target: Empty → Fast MERGE → 17 minutes
- Market caps target: Has some data → Slower MERGE → 34 minutes
- Volumes target: Empty → Fast MERGE → 17 minutes

---

### 4. **Query Plan Differences** (Possible)

**Hypothesis**: Snowflake optimizer might choose different execution plans.

**How It Works**:
- **Query optimizer**: Chooses execution plan based on:
  - Table statistics
  - Data distribution
  - Available resources
  - Concurrent queries

**Impact**:
- **Different plans**: Can have different performance characteristics
- **Plan caching**: First query's plan might be cached, reused, or optimized differently
- **Statistics updates**: Table statistics might change between queries

**Why This Matters**:
- Even with identical SQL, optimizer might choose different plans
- Plan differences can cause 2x performance variance
- Statistics freshness affects plan quality

---

### 5. **Data Distribution Differences** (Minor)

**Hypothesis**: Even if array sizes are identical, data distribution might differ.

**How It Works**:
- **Value ranges**: Different numeric ranges affect casting performance
- **Null distribution**: Different null patterns affect processing
- **Clustering skew**: Different data skew affects clustering effectiveness

**Impact**:
- **Large numbers**: `value[1]::float` might be slower for very large numbers (market caps)
- **Null handling**: More nulls = more processing overhead
- **Clustering**: Skewed data = less effective partition pruning

**Example**:
- Prices: Well-distributed values, few nulls → Good clustering
- Market caps: Very large numbers, some nulls → Slower casting, less effective clustering
- Volumes: Medium distribution → Medium performance

**Why Market Caps Might Be Slower**:
- Market cap values are typically much larger (billions vs dollars)
- Larger numbers might require more precision in casting
- Could affect clustering effectiveness

---

### 6. **Snowflake Query Queuing** (Possible)

**Hypothesis**: Queries might be queued if warehouse is at capacity.

**How It Works**:
- **Warehouse capacity**: NEXT_GEN_XL has limited concurrent query slots
- **Query queuing**: If warehouse is full, queries wait in queue
- **Queue order**: First-come-first-served, but can be preempted

**Impact**:
- **Queue time**: Queries might wait before starting
- **Resource allocation**: Queued queries get fewer resources
- **Preemption**: Long-running queries might be preempted

**Why This Matters**:
- If warehouse is busy, queries wait in queue
- Queue time adds to total runtime
- Resource contention increases runtime

---

## Most Likely Causes (Ranked)

### 1. **Concurrent Execution & Resource Contention** (Most Likely)

**Evidence**:
- Arrays are identical in size (rules out data differences)
- If all three run simultaneously, resource contention is expected
- Market caps taking 2x longer suggests it's "squeezed" between other queries

**Solution**:
- Run models sequentially (one at a time)
- Or increase warehouse size (more resources)
- Or use separate warehouses for each model

---

### 2. **Query Execution Order & Cache Warming** (Very Likely)

**Evidence**:
- First query is baseline (17 minutes)
- Subsequent queries might benefit from cache OR suffer from cache misses
- Cache benefits are unpredictable

**Solution**:
- Run models sequentially to ensure consistent cache state
- Or accept variance as normal (cache is unpredictable)

---

### 3. **Target Table State Differences** (Likely for Incremental)

**Evidence**:
- If models run at different times, target table states differ
- MERGE performance depends on target table size
- Clustering helps but not perfect

**Solution**:
- Run all models in same batch (consistent target table states)
- Or accept variance (target table states will differ over time)

---

### 4. **Data Distribution Differences** (Minor)

**Evidence**:
- Market cap values are much larger (billions vs dollars)
- Larger numbers might require more precision in casting
- Could affect clustering effectiveness

**Solution**:
- Accept variance (data distribution is inherent)
- Clustering helps but can't eliminate all variance

---

## Recommendations

### 1. **Run Models Sequentially** (Best for Consistency)

```bash
# Run one at a time to avoid resource contention
dbt run --select raw_coingecko_token_prices
dbt run --select raw_coingecko_token_market_caps
dbt run --select raw_coingecko_token_volumes
```

**Benefits**:
- ✅ Consistent performance (no resource contention)
- ✅ Predictable runtime
- ✅ Easier to debug

**Drawbacks**:
- ⚠️ Slower total time (can't parallelize)
- ⚠️ Less efficient warehouse usage

---

### 2. **Accept Variance as Normal** (Pragmatic)

**Reality**:
- Arrays are identical in size (good!)
- Variance is due to execution factors (normal)
- 2x variance (17 min vs 34 min) is acceptable for large data processing

**Benefits**:
- ✅ Can run in parallel (faster total time)
- ✅ Acceptable variance for this workload size

**Drawbacks**:
- ⚠️ Unpredictable runtime
- ⚠️ Harder to debug

---

### 3. **Monitor Subsequent Runs** (Validate Hypothesis)

**Test**:
- Run all three models again (incremental mode)
- Compare runtimes
- If variance persists, it's likely resource contention
- If variance disappears, it was cache/execution order

**Expected**:
- Subsequent runs should be faster (incremental processing)
- Variance should be smaller (less data to process)
- Resource contention should be less (smaller queries)

---

## Conclusion

**Key Finding**: Arrays are **identical in size**, so variance is **NOT** due to data characteristics.

**Most Likely Causes**:
1. **Concurrent execution & resource contention** (most likely)
2. **Query execution order & cache warming** (very likely)
3. **Target table state differences** (likely for incremental)
4. **Data distribution differences** (minor)

**Recommendation**:
- ✅ **Accept variance as normal** - 2x variance is acceptable for this workload
- ✅ **Run sequentially if consistency is critical** - Eliminates resource contention
- ✅ **Monitor subsequent runs** - Should be faster and more consistent (incremental processing)

**Bottom Line**: Since arrays are identical in size, the variance is due to **execution factors** (resource contention, cache, query plans), not data. This is **normal and expected** for parallel execution of large data processing queries.

