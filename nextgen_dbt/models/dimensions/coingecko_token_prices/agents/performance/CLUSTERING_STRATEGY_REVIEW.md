# Clustering Strategy Review: dim_daily_token_prices

Based on [Snowflake's clustering documentation](https://docs.snowflake.com/en/user-guide/tables-clustering-keys#strategies-for-selecting-clustering-keys), this document reviews our clustering decisions.

---

## Snowflake's Key Recommendations

### When to Cluster
1. **Table size**: Multiple terabytes (TB) of data
2. **Query patterns**: 
   - Selective queries (read small % of rows)
   - Queries that sort on clustering key
3. **Query frequency**: High ratio of queries to DML operations
4. **Column selection priority**:
   1. Columns used in **selective filters** (especially date columns)
   2. Columns used in **join predicates**
   3. Columns used in GROUP BY or ORDER BY (less helpful)

### Cardinality Guidelines
- **Too low**: Minimal pruning (e.g., Boolean column)
- **Too high**: Expensive to maintain (e.g., unique key, nanosecond timestamps)
- **Optimal**: Balance between pruning and grouping
- **Multi-column order**: **Lowest to highest cardinality**

### Important Notes
- Clustering on a **unique key** might cost more than benefit (unless point lookups are primary use case)
- For high cardinality columns, use **expressions** to reduce distinct values (e.g., `to_date(timestamp)`)
- Maximum **3-4 columns** per clustering key

---

## Current Clustering Decisions

### RAW Layer

**Current**: `cluster_by=["extraction_date", "coingecko_id"]`

**Cardinality Analysis**:
- `extraction_date`: **Low** (~100-1000 distinct values - number of extraction dates)
- `coingecko_id`: **High** (~10,000+ distinct values - number of tokens)

**Query Patterns**:
- Bronze queries: `WHERE extraction_date = max(extraction_date)` (selective filter)
- Bronze queries: `WHERE extraction_date > max(extraction_date)` (incremental filter)

**✅ Assessment**: **CORRECT**
- Order is correct (low → high cardinality)
- `extraction_date` is used in selective filters (matches Snowflake's #1 priority)
- Table size: Large (40GB+ for circulating_supply, 280GB+ for others)
- **Note**: `raw_coingecko_token_circulating_supply` has clustering disabled for initial load (sorting 1B+ rows causes spilling)

---

### BRONZE Layer

**Current**: `cluster_by=["date", "coingecko_id"]` (or `["extraction_date", "coingecko_id"]` for snapshot)

**Cardinality Analysis**:
- `date`: **Low** (~1,000-10,000 distinct values - number of days)
- `coingecko_id`: **High** (~10,000+ distinct values)

**Query Patterns**:
- Silver queries: `WHERE date >= dateadd(day, -3, max(date))` (selective filter, 3-day lookback)
- Silver queries: Joins on `(coingecko_id, date)`

**✅ Assessment**: **CORRECT**
- Order is correct (low → high cardinality)
- `date` is used in selective filters (matches Snowflake's #1 priority)
- `coingecko_id` is used in join predicates (matches Snowflake's #2 priority)
- Table size: Large (hundreds of GB)

---

### SILVER Layer

**Current**: 
- `silver_coingecko_token_unified`: `cluster_by=["date", "coingecko_id"]`
- `silver_coingecko_token_unified_by_chain`: `cluster_by=["date", "chain", "coingecko_id"]`

**Cardinality Analysis**:
- `date`: **Low** (~1,000-10,000 distinct values)
- `chain`: **Very Low** (~10-50 distinct values - number of chains)
- `coingecko_id`: **High** (~10,000+ distinct values)

**Query Patterns**:
- Gold queries: Filter by `date` ranges
- Gold queries: Join on `coingecko_id` or `(chain, contract_address)`

**✅ Assessment**: **CORRECT**
- Order is correct (low → high cardinality: date → chain → coingecko_id)
- `date` is used in selective filters
- `chain` and `coingecko_id` are used in join predicates
- Table size: Large (hundreds of GB)

---

### GOLD Layer

#### `dim_daily_chain_token_prices`

**Current**: `cluster_by=["date", "chain", "contract_address"]`

**Cardinality Analysis**:
- `date`: **Low** (~1,000-10,000 distinct values)
- `chain`: **Very Low** (~10-50 distinct values)
- `contract_address`: **Very High** (~100,000+ distinct values - unique per token per chain)

**Query Patterns** (from README):
```sql
-- Downstream joins use:
dim_daily_chain_token_prices.date = transfer_date 
AND dim_daily_chain_token_prices.chain = transfer_chain 
AND dim_daily_chain_token_prices.contract_address = transfer_contract_address
```

**⚠️ Assessment**: **POTENTIAL ISSUE**

**Problem**: `contract_address` has **very high cardinality** (potentially unique or near-unique)

**Snowflake's Warning**:
> "The cost of clustering on a unique key might be more than the benefit of clustering on that key, especially if point lookups are not the primary use case for that table."

**Analysis**:
- ✅ `date` and `chain` are good clustering keys (low cardinality, used in filters)
- ⚠️ `contract_address` is very high cardinality (expensive to maintain)
- ✅ But: Downstream queries **always** filter on all three columns (point lookups)
- ✅ This is a **point lookup use case** (exact match on all three columns)

**Recommendation**: **KEEP AS IS** (but monitor costs)
- Point lookups benefit from clustering on all three columns
- However, if clustering costs become high, consider:
  - Clustering on `["date", "chain"]` only (let Snowflake handle contract_address pruning naturally)
  - Or: Use expression to reduce `contract_address` cardinality (e.g., first N characters)

#### `dim_daily_token_prices_by_id`

**Current**: `cluster_by=["date", "coingecko_id"]`

**Cardinality Analysis**:
- `date`: **Low** (~1,000-10,000 distinct values)
- `coingecko_id`: **High** (~10,000+ distinct values)

**Query Patterns**:
- Joins on `(coingecko_id, date)`
- Filters by `date` ranges

**✅ Assessment**: **CORRECT**
- Order is correct (low → high cardinality)
- Both columns used in join predicates and filters
- Table size: Large (hundreds of GB)

---

## Summary of Clustering Decisions

| Layer | Model | Clustering Key | Assessment | Notes |
|-------|-------|----------------|------------|-------|
| **RAW** | All (except circulating_supply) | `["extraction_date", "coingecko_id"]` | ✅ Correct | Order correct, matches query patterns |
| **RAW** | `raw_coingecko_token_circulating_supply` | **Disabled** | ✅ Correct | Disabled for initial load (sorting 1B+ rows causes spilling) |
| **BRONZE** | All | `["date", "coingecko_id"]` | ✅ Correct | Order correct, matches query patterns |
| **BRONZE** | `bronze_coingecko_latest_metric_snapshot` | `["extraction_date", "coingecko_id"]` | ✅ Correct | Snapshot table uses extraction_date |
| **SILVER** | `silver_coingecko_token_unified` | `["date", "coingecko_id"]` | ✅ Correct | Order correct |
| **SILVER** | `silver_coingecko_token_unified_by_chain` | `["date", "chain", "coingecko_id"]` | ✅ Correct | Order correct (low → high) |
| **GOLD** | `dim_daily_chain_token_prices` | `["date", "chain", "contract_address"]` | ⚠️ Monitor | High cardinality on contract_address, but point lookups benefit |
| **GOLD** | `dim_daily_token_prices_by_id` | `["date", "coingecko_id"]` | ✅ Correct | Order correct |

---

## Recommendations

### 1. Keep Current Clustering (Most Models)

**✅ Keep as-is for**:
- All RAW models (except circulating_supply)
- All BRONZE models
- All SILVER models
- `dim_daily_token_prices_by_id` (GOLD)

**Rationale**: 
- Order is correct (low → high cardinality)
- Matches Snowflake's priorities (selective filters, join predicates)
- Table sizes are large enough to benefit

### 2. Monitor `dim_daily_chain_token_prices` Clustering Costs

**Current**: `cluster_by=["date", "chain", "contract_address"]`

**Action**: Monitor automatic clustering costs in Snowflake

**If costs become high, consider**:
- **Option A**: Reduce to `["date", "chain"]` only
  - Pro: Lower clustering costs
  - Con: May reduce pruning effectiveness for contract_address filters
  - Test: Compare query performance vs. clustering costs

- **Option B**: Use expression to reduce cardinality
  - Example: `cluster_by=["date", "chain", "SUBSTRING(contract_address, 1, 10)"]`
  - Pro: Reduces cardinality while preserving ordering
  - Con: May reduce pruning effectiveness
  - **Note**: Snowflake docs say "first 5 bytes" are used for VARCHAR clustering anyway

- **Option C**: Keep as-is if point lookups are primary use case
  - Pro: Optimal for exact matches on all three columns
  - Con: Higher clustering costs

### 3. Add Clustering to `raw_coingecko_token_circulating_supply` After Initial Load

**Current**: Clustering disabled for initial load

**Action**: After table is populated, add clustering manually:
```sql
ALTER TABLE RAW.DIMENSIONS.raw_coingecko_token_circulating_supply 
CLUSTER BY (extraction_date, coingecko_id);
```

**Rationale**: 
- Table will benefit from clustering for Bronze queries
- Initial load avoids expensive sort operation
- Adding clustering after load is more efficient

---

## Query Pattern Analysis

### Most Common Query Patterns

1. **Bronze → Silver**: 
   - Filter: `WHERE date >= dateadd(day, -3, max(date))` (3-day lookback)
   - Join: `ON (coingecko_id, date)`
   - **Clustering helps**: ✅ `date` enables partition pruning

2. **Silver → Gold**:
   - Filter: `WHERE date >= dateadd(day, -3, max(date))`
   - Join: `ON (coingecko_id, date)` or `ON (chain, contract_address, date)`
   - **Clustering helps**: ✅ `date` enables partition pruning

3. **Downstream (Processed Layer)**:
   - Join: `ON (date, chain, contract_address) = (transfer_date, transfer_chain, transfer_contract_address)`
   - **Clustering helps**: ✅ All three columns enable efficient joins

### Cardinality Impact on Clustering Costs

| Column | Cardinality | Clustering Cost | Benefit |
|--------|-------------|-----------------|---------|
| `date` | Low (~1K-10K) | Low | High (partition pruning) |
| `chain` | Very Low (~10-50) | Very Low | Medium (partition pruning) |
| `extraction_date` | Low (~100-1K) | Low | High (partition pruning) |
| `coingecko_id` | High (~10K+) | Medium | High (join efficiency) |
| `contract_address` | Very High (~100K+) | **High** | High (point lookups) |

**Key Insight**: `contract_address` is the most expensive to cluster, but point lookups benefit from it.

---

## Conclusion

**Overall Assessment**: ✅ **Clustering decisions are well-aligned with Snowflake's recommendations**

**Key Strengths**:
1. ✅ Column order follows cardinality guidelines (low → high)
2. ✅ Prioritizes columns used in selective filters (date, extraction_date)
3. ✅ Includes columns used in join predicates (coingecko_id, chain, contract_address)
4. ✅ Appropriate for large tables (hundreds of GB to TB)

**Areas to Monitor**:
1. ⚠️ `dim_daily_chain_token_prices`: Monitor clustering costs for `contract_address` (very high cardinality)
2. ⚠️ `raw_coingecko_token_circulating_supply`: Add clustering after initial load completes

**Recommendation**: Keep current clustering strategy, but monitor costs for `dim_daily_chain_token_prices` and adjust if needed.

---

## Next Steps: Refine with Actual Cardinality Data

**Status**: ⏳ **Pending - Tables need to be created first**

Once all layers are built (RAW → BRONZE → SILVER → GOLD), run the cardinality analysis queries to refine these recommendations:

**File**: `CLUSTERING_CARDINALITY_ANALYSIS.sql`

**What to do**:
1. ✅ Wait for RAW layer to complete (currently in progress)
2. ✅ Run BRONZE layer full refresh
3. ✅ Run SILVER layer full refresh
4. ✅ Run GOLD layer full refresh
5. ✅ Run `CLUSTERING_CARDINALITY_ANALYSIS.sql` queries
6. ✅ Share results to refine clustering recommendations

**Key metrics to gather**:
- Distinct values for all clustering key columns
- Cardinality ratios (rows per distinct value)
- `contract_address` cardinality in `dim_daily_chain_token_prices` (most critical)
- Date ranges and extraction_date counts

**After gathering data**: This document will be updated with:
- Actual cardinality numbers (replacing estimates)
- Specific cost/benefit analysis for `contract_address`
- Refined clustering recommendations based on real data

