# Silver Incremental Processing Plan

## Current Situation

**File**: `silver_chain_contract_addresses_map.sql`

**Configuration**:
- `materialized="incremental"`
- `unique_key=["coingecko_token_id", "chain", "contract_address"]`
- `incremental_strategy="merge"`

**Current Behavior**:
- ❌ **No incremental filter** - processes ALL rows from Bronze on every run
- ✅ Relies on Bronze models to only send new/changed rows
- ✅ Merge strategy handles updates/inserts using `unique_key`

## Analysis

### How It Currently Works

1. **Bronze Layer** (upstream):
   - `bronze_chain_contract_addresses_coingecko`: Filters with `not in (select from bronze)`
   - `bronze_chain_contract_addresses_seed`: Filters with `not in (select from bronze)`
   - Bronze only sends rows that don't exist in Bronze tables

2. **Silver Layer** (current):
   - UNIONs all rows from both Bronze sources
   - QUALIFY deduplicates by `(chain, contract_address)` with priority
   - **No filter** - processes everything Bronze sends
   - Merge strategy updates/inserts based on `unique_key`

### The Problem

**Gap**: Bronze filters on Bronze tables, but doesn't know about Silver. So:
- If a row exists in Silver but not in Bronze (e.g., after Bronze rebuild), Bronze will send it
- Silver will process it and merge (will UPDATE if `unique_key` matches)
- This is correct behavior, but inefficient if Bronze sends many unchanged rows

**Performance Impact**:
- If Bronze sends 1000 rows, Silver processes all 1000 rows
- Merge operation scans Silver table to find matches
- For large Silver tables, this could be slow

### Should We Add an Incremental Filter?

**Option 1: Add Filter After QUALIFY** ✅ **RECOMMENDED**
```sql
select ... from all_token_metadata
qualify row_number() over (...) = 1
{% if is_incremental() %}
    where (coingecko_token_id, chain, contract_address) not in (
        select coingecko_token_id, chain, contract_address from {{ this }}
    )
{% endif %}
```

**Pros**:
- ✅ Skips rows that already exist in Silver (more efficient)
- ✅ Still processes new/changed rows from Bronze
- ✅ QUALIFY deduplication happens first (correct priority logic)
- ✅ Merge will still UPDATE if Bronze sends updated data (but filter prevents unnecessary processing)

**Cons**:
- ⚠️ If Bronze sends a row with same `unique_key` but different data, filter will skip it
- ⚠️ But Bronze already filters, so Bronze shouldn't send unchanged rows anyway

**When Filter Would Skip Rows**:
- Row exists in Silver with same `(coingecko_token_id, chain, contract_address)`
- Bronze sends it anyway (shouldn't happen if Bronze filter works correctly)
- Filter skips it → Merge never happens → No update

**When Filter Would Process Rows**:
- New row (doesn't exist in Silver) → Filter passes → Merge inserts
- Changed row from Bronze (Bronze filter didn't catch it) → Filter passes → Merge updates

**Option 2: No Filter (Current)** ⚠️ **ACCEPTABLE BUT SUBOPTIMAL**
- Processes all rows from Bronze
- Merge handles everything
- Less efficient but simpler

**Option 3: Filter Before QUALIFY** ❌ **NOT RECOMMENDED**
- Would break deduplication logic
- QUALIFY needs to run on full union to work correctly

## Recommendation

**Add incremental filter AFTER QUALIFY** (Option 1)

**Rationale**:
1. **Performance**: Skips unnecessary processing of rows that already exist in Silver
2. **Correctness**: QUALIFY deduplication happens first (preserves priority logic)
3. **Safety**: Bronze already filters, so this is a safety net
4. **Updates**: If Bronze sends updated data, filter won't skip it (Bronze filter should catch unchanged rows)

**Edge Case Handling**:
- **Rigorous Analysis** (see `SILVER_INCREMENTAL_RIGOROUS_ANALYSIS.md`):
  - ✅ **CAN OCCUR** in 2 scenarios:
    1. Bronze full-refresh (first run) while Silver exists
    2. Bronze rebuild (dropped/rebuilt) while Silver exists
  - ❌ **CANNOT OCCUR** in normal incremental runs (Bronze and Silver are in sync)
  - **Frequency**: Rare but possible (only when Bronze is rebuilt)
  - **Impact**: If Bronze data changed, Silver won't update (filter skips it)
  - **Solution**: Use full-refresh for Silver when Bronze is rebuilt
  - **Recommendation**: Add filter with documentation about this edge case

## Implementation Plan

### Step 1: Add Incremental Filter

Add filter after QUALIFY in final SELECT:

```sql
select 
    coingecko_token_id,
    chain,
    contract_address,
    json,
    symbol,
    decimals,
    source_system,
    ingested_at
from all_token_metadata
qualify row_number() over (
    partition by lower(chain), lower(contract_address)
    order by priority
) = 1
{% if is_incremental() %}
    -- Incremental filter: Skip rows that already exist in Silver
    -- Filter is applied AFTER QUALIFY to preserve priority-based deduplication
    -- Bronze already filters, so this is primarily a performance optimization
    -- Note: If Bronze sends updated data for existing rows, filter will skip them
    --       (Bronze filter should prevent this, but if Bronze is rebuilt, use full-refresh for Silver)
    where (coingecko_token_id, chain, contract_address) not in (
        select coingecko_token_id, chain, contract_address from {{ this }}
    )
{% endif %}
```

### Step 2: Update Comments

Update the INCREMENTAL PROCESSING section to reflect the new filter:

```sql
-- INCREMENTAL PROCESSING:
--   - Step 1: UNIONs all rows from bronze_chain_contract_addresses_coingecko (priority 1) and bronze_chain_contract_addresses_seed (priority 2)
--   - Step 2: Applies QUALIFY to deduplicate: when multiple rows exist for same (chain, contract_address), keeps the one with lower priority
--   - Step 3: Filters out rows that already exist in Silver (incremental filter)
--   - Step 4: Merge strategy uses unique_key to merge remaining rows
--   - Unique Key: ["coingecko_token_id", "chain", "contract_address"] - preserves all historical mappings
--   - Merge Strategy: Uses unique_key to merge new rows, updating existing rows if they match
--   - Important: Filter is applied AFTER QUALIFY to preserve priority-based deduplication
--   - Note: Bronze already filters, so this filter is primarily a performance optimization
```

### Step 3: Testing

Test scenarios:
1. **New row from Bronze**: Should be processed and inserted
2. **Updated row from Bronze**: Should be processed and updated (if Bronze filter doesn't catch it)
3. **Existing row in Silver**: Should be skipped by filter (performance optimization)
4. **Priority deduplication**: Should still work correctly (QUALIFY happens before filter)

## Row Count Check: Is Optimization Worth It?

### Decision Framework

**Add filter if**:
- Silver table is large (>10K rows)
- Most incremental runs process few new rows (<10% of Bronze output)
- Performance is a concern

**Skip filter if**:
- Silver table is small (<1K rows)
- Most incremental runs process many new rows (>50% of Bronze output)
- Simplicity is preferred

### Performance Analysis

**Current (No Filter)**:
- Processes ALL rows from Bronze
- Merge: O(n × m) where n = rows from Bronze, m = rows in Silver
- If Bronze sends 1000 rows and Silver has 100K rows → 100M comparisons
- Snowflake optimizes merge operations (uses indexes/clustering)

**With Filter**:
- Filters out rows that exist in Silver
- Filter check: O(n × m) to check existence
- Merge: O(k × m) where k = filtered rows (k < n)
- If 90% of rows already exist → Only 10% processed in merge

**Break-even**: Filter is beneficial if most rows from Bronze already exist in Silver.

### Recommendation

**Check Silver table row count**:
```sql
SELECT COUNT(*) FROM SILVER.DIMENSIONS.silver_chain_contract_addresses_map;
```

- **If < 1K rows**: Skip filter (simplicity > performance)
- **If > 10K rows**: Add filter (performance > complexity)
- **If 1K-10K rows**: Add filter (marginal benefit, but low cost)

## Alternative: Keep Current Approach

If we keep the current approach (no filter):

**Pros**:
- ✅ Simpler (no filter logic)
- ✅ Always processes all rows from Bronze (no risk of skipping updates)
- ✅ Merge handles everything correctly
- ✅ No edge case concerns

**Cons**:
- ❌ Less efficient (processes all rows even if they exist in Silver)
- ❌ Merge operation scans Silver table for all rows (could be slow for large tables)

**Recommendation**: 
1. **Check row count** to decide
2. If large (>10K), add filter with documentation
3. If small (<1K), keep current approach for simplicity

