# Incremental Logic Analysis: dim_chain_contract_addresses

## Overview

This document analyzes the incremental processing strategy at each layer of the `dim_chain_contract_addresses` flow, from RAW → BRONZE → SILVER → GOLD. Understanding the incremental logic is critical for:
- **Performance**: Ensuring only new/changed data is processed
- **Data Quality**: Preventing duplicates and ensuring consistency
- **Debugging**: Understanding why certain rows are or aren't included

---

## Layer-by-Layer Analysis

### RAW Layer

#### `raw_chain_contract_addresses_coingecko`
**Materialization**: `incremental` table  
**Unique Key**: `["coingecko_token_id", "chain_raw", "contract_address", "extraction_date"]`  
**Incremental Strategy**: `merge`  
**Clustering**: `["extraction_date", "coingecko_token_id"]`

**Incremental Filter Logic**:
```sql
{% if is_incremental() %}
    where extraction_date > (select max(extraction_date) from {{ this }})
{% endif %}
```

**How It Works**:
1. **First Run (Full Refresh)**: Processes ALL `extraction_date` values from source
2. **Subsequent Runs (Incremental)**: Only processes rows where `extraction_date > max(extraction_date)` in existing table
3. **Merge Strategy**: Uses `unique_key` to merge new rows, updating existing rows if they match

**Key Points**:
- ✅ **Optimization**: Filter applied at source level (in `parsed_json` CTE) to avoid parsing JSON for historical extractions
- ✅ **Audit Trail**: Includes `extraction_date` in unique key to preserve historical snapshots
- ⚠️ **Note**: If CoinGecko re-extracts metadata for an old date, it will create a new row (different `extraction_date`)

**Example Scenario**:
- **Day 1**: Source has `extraction_date = '2025-01-01'` → RAW table gets all rows with `extraction_date = '2025-01-01'`
- **Day 2**: Source has `extraction_date = '2025-01-02'` → RAW table only processes rows with `extraction_date = '2025-01-02'`
- **Day 3**: Source has `extraction_date = '2025-01-03'` → RAW table only processes rows with `extraction_date = '2025-01-03'`

---

#### `raw_chain_contract_addresses_seed`
**Materialization**: `view`  
**Incremental Strategy**: N/A (static seed data)

**How It Works**:
- Seed data is static (CSV file)
- No incremental logic needed - view always reflects current seed file state
- Changes to seed file require manual update

**Key Points**:
- ✅ **Simplicity**: View ensures seed data is always current
- ⚠️ **Note**: Seed changes require downstream models to detect changes (handled in Bronze layer)

---

### BRONZE Layer

#### `bronze_chain_contract_addresses_coingecko`
**Materialization**: `incremental` table  
**Unique Key**: `["coingecko_token_id", "chain", "contract_address"]`  
**Incremental Strategy**: `merge`  
**Clustering**: None (consider adding `["chain", "contract_address"]`)

**Incremental Filter Logic**:
```sql
-- Step 1: Filter to latest extraction_date from RAW
where r.extraction_date = (select max_date from max_extraction)

-- Step 2: Filter out rows already in Bronze table
{% if is_incremental() %}
    where (coingecko_token_id, chain, contract_address) not in (
        select coingecko_token_id, chain, contract_address from {{ this }}
    )
{% endif %}
```

**How It Works**:
1. **First Run (Full Refresh)**:
   - Gets `max(extraction_date)` from RAW table
   - Processes all rows from RAW where `extraction_date = max(extraction_date)`
   - Applies business logic (chain mapping, Stellar normalization, address lowercasing)
   - Inserts all rows into Bronze table

2. **Subsequent Runs (Incremental)**:
   - Gets `max(extraction_date)` from RAW table
   - Processes rows from RAW where `extraction_date = max(extraction_date)` (newest extraction only)
   - Applies business logic
   - Filters out rows where `(coingecko_token_id, chain, contract_address)` already exists in Bronze table
   - Merges remaining rows using `unique_key`

**Key Points**:
- ✅ **Latest Extraction Only**: Only processes the most recent `extraction_date` from RAW (not all historical extractions)
- ✅ **Deduplication**: `unique_key` ensures one row per `(coingecko_token_id, chain, contract_address)`
- ⚠️ **Important**: If CoinGecko updates metadata for a token, the new row will replace the old one (same `unique_key`)
- ⚠️ **Gap**: If RAW has multiple extractions for the same day, only the latest is processed (by design)

**Example Scenario**:
- **Day 1**: RAW has `extraction_date = '2025-01-01'` with token `bitcoin` on `ethereum`
  - Bronze processes this row and inserts it
- **Day 2**: RAW has `extraction_date = '2025-01-02'` with updated metadata for `bitcoin` on `ethereum` (e.g., different decimals)
  - Bronze processes only `extraction_date = '2025-01-02'` rows
  - Bronze filters out `bitcoin` on `ethereum` if it already exists (but merge will update it if metadata changed)
  - Result: Bronze table has latest metadata for `bitcoin` on `ethereum`

**Potential Issue**:
- If RAW has `extraction_date = '2025-01-01'` and `extraction_date = '2025-01-02'` both in source, Bronze only processes `2025-01-02`
- This is correct behavior (we want latest metadata), but means historical metadata snapshots are not preserved in Bronze

---

#### `bronze_chain_contract_addresses_seed`
**Materialization**: `incremental` table  
**Unique Key**: `["coingecko_token_id", "chain", "contract_address"]`  
**Incremental Strategy**: `merge`  
**Clustering**: None (consider adding `["chain", "contract_address"]`)

**Incremental Filter Logic**:
```sql
{% if is_incremental() %}
    where (coingecko_token_id, chain, contract_address) not in (
        select coingecko_token_id, chain, contract_address from {{ this }}
    )
{% endif %}
```

**How It Works**:
1. **First Run (Full Refresh)**:
   - Reads all rows from seed (via RAW view)
   - Applies business logic (Stellar normalization, address lowercasing)
   - Inserts all rows into Bronze table

2. **Subsequent Runs (Incremental)**:
   - Reads all rows from seed (via RAW view)
   - Applies business logic
   - Filters out rows where `(coingecko_token_id, chain, contract_address)` already exists in Bronze table
   - Merges remaining rows using `unique_key`

**Key Points**:
- ✅ **Seed Changes**: If seed file is updated with new rows, they will be processed
- ✅ **Seed Updates**: If seed file updates existing rows, merge will update them (same `unique_key`)
- ⚠️ **Note**: Seed is static, so incremental runs typically process 0 rows (unless seed file changed)
- ⚠️ **Performance**: Reads entire seed file on every run (but seed is small, so acceptable)

**Example Scenario**:
- **Initial State**: Seed has 100 rows → Bronze processes all 100 rows
- **Seed Update**: Seed file updated with 5 new rows → Bronze processes only the 5 new rows (filters out existing 100)
- **Seed Modification**: Seed file updates decimals for existing token → Bronze merge updates the row

---

### SILVER Layer

#### `silver_chain_contract_addresses_map`
**Materialization**: `incremental` table  
**Unique Key**: `["coingecko_token_id", "chain", "contract_address"]`  
**Incremental Strategy**: `merge`  
**Clustering**: None (consider adding `["chain", "contract_address"]`)

**Incremental Filter Logic**:
```sql
-- No explicit incremental filter - relies on upstream incremental logic
-- Uses QUALIFY for deduplication (priority-based)
qualify row_number() over (
    partition by lower(chain), lower(contract_address)
    order by priority
) = 1
```

**How It Works**:
1. **First Run (Full Refresh)**:
   - UNIONs all rows from `bronze_chain_contract_addresses_coingecko` (priority 1) and `bronze_chain_contract_addresses_seed` (priority 2)
   - Applies QUALIFY to deduplicate: when multiple rows exist for same `(chain, contract_address)`, keeps the one with lower priority
   - Inserts all rows into Silver table

2. **Subsequent Runs (Incremental)**:
   - UNIONs all rows from both Bronze sources
   - Applies QUALIFY to deduplicate
   - Merge strategy uses `unique_key` to merge new/changed rows

**Key Points**:
- ✅ **No Explicit Filter**: Relies on upstream Bronze models to only send new/changed rows
- ✅ **Deduplication**: QUALIFY ensures one row per `(chain, contract_address)` based on priority
- ⚠️ **Important**: If Bronze sends a row that already exists in Silver (same `unique_key`), merge will update it
- ⚠️ **Gap**: No explicit incremental filter means Silver processes all rows from Bronze on every run (but Bronze only sends new/changed rows, so this is efficient)

**Example Scenario**:
- **Day 1**: Bronze has `bitcoin` on `ethereum` from CoinGecko (priority 1)
  - Silver processes this row and inserts it
- **Day 2**: Seed is updated with `bitcoin` on `ethereum` (priority 2)
  - Bronze processes the seed row
  - Silver UNIONs both Bronze sources
  - QUALIFY keeps CoinGecko row (priority 1 < priority 2)
  - Result: Silver still has CoinGecko row (seed row is filtered out by QUALIFY)

**Potential Issue**:
- If Bronze sends all rows on every run (even unchanged ones), Silver will process them all
- However, merge strategy with `unique_key` ensures no duplicates are created
- This is acceptable because Bronze only sends new/changed rows (due to its incremental filter)

---

### GOLD Layer

#### `dim_chain_contract_addresses`
**Materialization**: `view`  
**Incremental Strategy**: N/A (always current)

**How It Works**:
- Simple pass-through view over `silver_chain_contract_addresses_map`
- Always reflects current state of Silver table
- No incremental logic needed

**Key Points**:
- ✅ **Freshness**: View ensures Gold table is always current (no stale data)
- ✅ **Simplicity**: No incremental logic to maintain
- ⚠️ **Note**: View queries Silver table on every access (but Silver is incremental, so this is efficient)

---

## Incremental Flow Summary

```
RAW (incremental by extraction_date)
  ↓ (filters to latest extraction_date)
BRONZE (incremental by unique_key, processes only latest extraction_date)
  ↓ (sends new/changed rows only)
SILVER (incremental by unique_key, deduplicates by priority)
  ↓ (always current)
GOLD (view, always current)
```

**Key Insights**:
1. **RAW**: Preserves historical snapshots by including `extraction_date` in unique key
2. **BRONZE**: Only processes latest `extraction_date` (doesn't preserve historical snapshots)
3. **SILVER**: Combines both Bronze sources and deduplicates by priority
4. **GOLD**: Always current view over Silver

---

## Potential Issues & Recommendations

### Issue 1: Bronze Only Processes Latest Extraction
**Problem**: Bronze only processes `max(extraction_date)` from RAW, so historical metadata snapshots are not preserved in Bronze.

**Impact**: If CoinGecko updates metadata for a token, the old metadata is lost in Bronze (but preserved in RAW).

**Recommendation**: 
- ✅ **Current approach is correct**: We want latest metadata in Bronze, not historical snapshots
- ✅ **Historical data preserved**: RAW layer preserves all `extraction_date` snapshots if needed

### Issue 2: Silver Has No Explicit Incremental Filter
**Problem**: Silver processes all rows from Bronze on every run (no explicit filter).

**Impact**: 
- If Bronze sends all rows (even unchanged ones), Silver will process them all
- However, merge strategy prevents duplicates

**Recommendation**:
- ✅ **Current approach is acceptable**: Bronze only sends new/changed rows, so Silver is efficient
- ⚠️ **Consider adding explicit filter**: Add `{% if is_incremental() %}` filter to Silver for clarity and performance

**Proposed Fix**:
```sql
{% if is_incremental() %}
    where (coingecko_token_id, chain, contract_address) not in (
        select coingecko_token_id, chain, contract_address from {{ this }}
    )
{% endif %}
```

### Issue 3: Seed Reads Entire File on Every Run
**Problem**: `bronze_chain_contract_addresses_seed` reads entire seed file on every run.

**Impact**: 
- Small performance overhead (seed is small, so acceptable)
- If seed file is large, this could be inefficient

**Recommendation**:
- ✅ **Current approach is acceptable**: Seed is small (~100 rows), so overhead is minimal
- ⚠️ **Consider optimization**: If seed grows, consider adding row hash to detect changes

### Issue 4: Missing Clustering Keys
**Problem**: Bronze and Silver tables don't have clustering keys.

**Impact**: 
- Query performance may be suboptimal for large tables
- Joins on `(chain, contract_address)` may be slow

**Recommendation**:
- ⚠️ **Add clustering to Bronze**: `cluster_by=["chain", "contract_address"]`
- ⚠️ **Add clustering to Silver**: `cluster_by=["chain", "contract_address"]`

---

## Testing Incremental Logic

### Test 1: New Extraction Date in RAW
```sql
-- Insert new extraction_date into source
INSERT INTO PROD_LANDING.raw_coingecko_token_metadata (source_json, extraction_date)
VALUES ('{"id": "test-token", "symbol": "TEST", "detail_platforms": {"ethereum": {"contract_address": "0x123", "decimal_place": 18}}}', '2025-01-10');

-- Run incremental
dbt run --select raw_chain_contract_addresses_coingecko

-- Verify: Only new extraction_date rows are in RAW table
SELECT DISTINCT extraction_date FROM RAW.DIMENSIONS.raw_chain_contract_addresses_coingecko ORDER BY extraction_date DESC LIMIT 5;
```

### Test 2: Updated Metadata in RAW
```sql
-- Update metadata for existing token (new extraction_date)
INSERT INTO PROD_LANDING.raw_coingecko_token_metadata (source_json, extraction_date)
VALUES ('{"id": "bitcoin", "symbol": "BTC", "detail_platforms": {"ethereum": {"contract_address": "0x2260FAC5E5542a773Aa44fBCfeDf7C193bc2C599", "decimal_place": 8}}}', '2025-01-10');

-- Run incremental
dbt run --select bronze_chain_contract_addresses_coingecko

-- Verify: Bronze has updated metadata (decimals changed from 18 to 8)
SELECT coingecko_token_id, chain, contract_address, decimals 
FROM BRONZE.DIMENSIONS.bronze_chain_contract_addresses_coingecko 
WHERE coingecko_token_id = 'bitcoin' AND chain = 'ethereum';
```

### Test 3: New Seed Row
```sql
-- Add new row to seed file
-- Run incremental
dbt run --select bronze_chain_contract_addresses_seed

-- Verify: New seed row is in Bronze table
SELECT * FROM BRONZE.DIMENSIONS.bronze_chain_contract_addresses_seed 
WHERE coingecko_token_id = 'new-token';
```

### Test 4: Priority-Based Deduplication in Silver
```sql
-- Ensure CoinGecko row (priority 1) exists
-- Add seed row (priority 2) for same (chain, contract_address)
-- Run incremental
dbt run --select silver_chain_contract_addresses_map

-- Verify: Silver has CoinGecko row (priority 1), not seed row (priority 2)
SELECT coingecko_token_id, chain, contract_address, source_system 
FROM SILVER.DIMENSIONS.silver_chain_contract_addresses_map 
WHERE chain = 'ethereum' AND contract_address = '0x123';
```

---

## Summary

The incremental logic in `dim_chain_contract_addresses` is well-designed for the use case:
- ✅ **RAW**: Preserves historical snapshots
- ✅ **BRONZE**: Processes only latest metadata (efficient)
- ✅ **SILVER**: Combines sources and deduplicates by priority
- ✅ **GOLD**: Always current view

**Recommendations**:
1. Consider adding explicit incremental filter to Silver for clarity
2. Add clustering keys to Bronze and Silver for better query performance
3. Monitor Bronze table size to ensure incremental logic is working correctly

