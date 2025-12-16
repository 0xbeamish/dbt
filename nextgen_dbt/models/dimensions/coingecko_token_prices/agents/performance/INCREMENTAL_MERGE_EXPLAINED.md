# How Incremental Merge Works: Step-by-Step

## Example Model: `raw_coingecko_metrics_snapshots`

**Configuration:**
```sql
materialized="incremental"
unique_key=["coingecko_id", "extraction_date"]
incremental_strategy="merge"
```

**Incremental Filter:**
```sql
where extraction_date > (select max(extraction_date) from {{ this }})
```

---

## Step-by-Step Execution Sequence

### **First Run (Full Refresh)**

1. **dbt checks `is_incremental()`**: Returns `false` (table doesn't exist yet)
2. **Incremental filter is SKIPPED**: The `{% if is_incremental() %}` block is not executed
3. **Source query runs**: Reads ALL rows from `PROD_LANDING.raw_coingecko_token_realtime_data`
   - No date filtering applied
   - Parses ALL JSON for ALL extraction_dates
4. **JSON parsing**: `parse_json(source_json)` runs on all rows
5. **Flattening**: `lateral flatten(input => data)` creates one row per token per extraction_date
6. **Table creation**: dbt creates new table `RAW.DIMENSIONS.raw_coingecko_metrics_snapshots`
7. **All rows inserted**: All parsed/flattened rows are inserted into the new table

**Result**: Table contains all historical data (e.g., extraction_dates: 2025-01-01, 2025-01-02, ..., 2025-01-09)

---

### **Second Run (Incremental - Day 2)**

**Assumptions:**
- Existing table has `max(extraction_date) = '2025-01-09'`
- Source table now has new `extraction_date = '2025-01-10'` with 10,000 tokens

**Step-by-Step:**

1. **dbt checks `is_incremental()`**: Returns `true` (table exists)
2. **dbt queries existing table**: 
   ```sql
   SELECT MAX(extraction_date) FROM RAW.DIMENSIONS.raw_coingecko_metrics_snapshots
   ```
   - Result: `'2025-01-09'`
   - **This is a FAST query** - only reads one value from existing table (uses index/clustering)

3. **Incremental filter is APPLIED**:
   ```sql
   where extraction_date > '2025-01-09'
   ```
   - **CRITICAL**: This filter is applied to the SOURCE table BEFORE JSON parsing
   - Source table is filtered to only rows where `extraction_date = '2025-01-10'`
   - **Only 1 row** (or a few rows if multiple extractions on same day) is read from source
   - **500GB source table → only ~500MB read** (only new extraction_date)

4. **JSON parsing**: `parse_json(source_json)` runs ONLY on the filtered rows
   - **Only parses JSON for extraction_date = '2025-01-10'**
   - **Avoids parsing 500GB of historical JSON**

5. **Flattening**: `lateral flatten(input => data)` creates rows for new extraction_date
   - Creates ~10,000 rows (one per token for extraction_date = '2025-01-10')

6. **Merge preparation**: dbt prepares to merge new rows into existing table
   - New rows: ~10,000 rows with `(coingecko_id, extraction_date)` combinations
   - Existing table: ~1.3M rows (130 days × 10,000 tokens)

7. **Merge execution** (Snowflake `MERGE` statement):
   ```sql
   MERGE INTO RAW.DIMENSIONS.raw_coingecko_metrics_snapshots AS target
   USING (
       -- New rows from incremental query (~10,000 rows)
       SELECT coingecko_id, extraction_date, symbol, name, ...
       FROM (incremental query results)
   ) AS source
   ON target.coingecko_id = source.coingecko_id 
      AND target.extraction_date = source.extraction_date  -- unique_key match
   WHEN MATCHED THEN
       UPDATE SET ...  -- Update existing row if unique_key matches
   WHEN NOT MATCHED THEN
       INSERT (coingecko_id, extraction_date, symbol, name, ...)
       VALUES (source.coingecko_id, source.extraction_date, ...)
   ```

8. **Merge logic**:
   - **For each new row**, Snowflake checks if `(coingecko_id, extraction_date)` exists in target table
   - **If exists** (MATCHED): Updates the existing row with new values
   - **If not exists** (NOT MATCHED): Inserts new row
   - **In this case**: All ~10,000 rows are NEW (extraction_date = '2025-01-10' doesn't exist yet)
   - **Result**: All ~10,000 rows are INSERTED

**Result**: Table now contains all historical data + new extraction_date (2025-01-01 through 2025-01-10)

---

### **Third Run (Incremental - Day 3, with Re-extraction)**

**Assumptions:**
- Existing table has `max(extraction_date) = '2025-01-10'`
- Source table has:
  - `extraction_date = '2025-01-10'` (re-extracted with updated data for some tokens)
  - `extraction_date = '2025-01-11'` (new extraction)

**Step-by-Step:**

1. **dbt checks `is_incremental()`**: Returns `true`
2. **dbt queries existing table**: 
   ```sql
   SELECT MAX(extraction_date) FROM RAW.DIMENSIONS.raw_coingecko_metrics_snapshots
   ```
   - Result: `'2025-01-10'`

3. **Incremental filter is APPLIED**:
   ```sql
   where extraction_date > '2025-01-10'
   ```
   - **WAIT!** This only gets `extraction_date = '2025-01-11'`
   - **Does NOT get re-extracted `extraction_date = '2025-01-10'`**
   - **This is a GAP**: Re-extractions of the same date are not picked up!

4. **JSON parsing**: Only parses JSON for `extraction_date = '2025-01-11'`

5. **Flattening**: Creates ~10,000 rows for `extraction_date = '2025-01-11'`

6. **Merge execution**:
   - New rows: ~10,000 rows with `extraction_date = '2025-01-11'`
   - All are NEW (extraction_date = '2025-01-11' doesn't exist yet)
   - **Result**: All ~10,000 rows are INSERTED

**Result**: Table has extraction_dates 2025-01-01 through 2025-01-11, but re-extracted 2025-01-10 data is NOT updated

---

## Key Insights

### **1. Incremental Filter Limits Source Reads**

**The filter `extraction_date > max(extraction_date)` is applied to the SOURCE table BEFORE any processing:**

```sql
-- This filter runs FIRST, on the source table
where extraction_date > (select max(extraction_date) from {{ this }})
```

**Impact:**
- ✅ **First run**: Reads all 500GB (unavoidable)
- ✅ **Subsequent runs**: Only reads rows where `extraction_date > max(existing)`
- ✅ **If max(existing) = '2025-01-10'**: Only reads rows with `extraction_date = '2025-01-11'` (or later)
- ✅ **Massive reduction**: 500GB → ~500MB per run (only new extraction_date)

**Why this works:**
- Snowflake can use partitioning/clustering on `extraction_date` to quickly filter
- Only scans the partition(s) for new extraction_dates
- JSON parsing only happens on filtered rows (huge performance win)

---

### **2. Unique Key Defines Merge Matching**

**The `unique_key=["coingecko_id", "extraction_date"]` tells dbt how to match rows:**

```sql
-- dbt generates this MERGE statement:
MERGE INTO target_table
USING new_rows
ON target.coingecko_id = source.coingecko_id 
   AND target.extraction_date = source.extraction_date  -- unique_key columns
```

**Behavior:**
- **If `(coingecko_id, extraction_date)` exists in target**: UPDATE existing row
- **If `(coingecko_id, extraction_date)` doesn't exist**: INSERT new row

**Example:**
- Existing: `(bitcoin, '2025-01-10', price=50000)`
- New: `(bitcoin, '2025-01-10', price=51000)` ← Same unique_key!
- **Result**: UPDATE existing row (price changes from 50000 to 51000)

**But wait!** The incremental filter prevents this from happening:
- Filter: `extraction_date > '2025-01-10'` → Only gets `extraction_date = '2025-01-11'`
- Re-extracted `extraction_date = '2025-01-10'` is NOT included in new rows
- **So UPDATE never happens for re-extractions of the same date**

---

### **3. Merge Strategy Handles Updates vs. Inserts**

**`incremental_strategy="merge"` uses Snowflake's `MERGE` statement:**

**Advantages:**
- ✅ Handles both INSERTs and UPDATEs in one operation
- ✅ Atomic operation (all or nothing)
- ✅ Efficient (Snowflake optimizes merge operations)

**How it works:**
1. dbt compiles your SELECT query (with incremental filter)
2. dbt runs the query to get "new rows"
3. dbt generates a `MERGE` statement:
   ```sql
   MERGE INTO target_table AS target
   USING (new_rows) AS source
   ON target.unique_key_col1 = source.unique_key_col1 
      AND target.unique_key_col2 = source.unique_key_col2
   WHEN MATCHED THEN UPDATE SET ...
   WHEN NOT MATCHED THEN INSERT ...
   ```
4. Snowflake executes the MERGE:
   - For each new row, checks if unique_key exists in target
   - If exists: Updates target row
   - If not exists: Inserts new row

---

## Performance Optimization: Why Filter Location Matters

### **✅ CORRECT (Current Implementation):**

```sql
with parsed_json as (
    select
        extraction_date,
        parse_json(source_json) as data
    from {{ source("PROD_LANDING", "raw_coingecko_token_realtime_data") }}
    {% if is_incremental() %}
        where extraction_date > (select max(extraction_date) from {{ this }})
    {% endif %}
)
```

**Benefits:**
- Filter applied BEFORE JSON parsing
- Only reads new extraction_dates from source (500GB → 500MB)
- Only parses JSON for new extraction_dates (huge CPU savings)
- Only flattens new extraction_dates (huge memory savings)

**Performance:**
- First run: ~30 minutes (parses all 500GB)
- Subsequent runs: ~2 minutes (only parses new 500MB)

---

### **❌ INCORRECT (Filter After Parsing):**

```sql
with parsed_json as (
    select
        extraction_date,
        parse_json(source_json) as data
    from {{ source("PROD_LANDING", "raw_coingecko_token_realtime_data") }}
    -- NO FILTER HERE - reads all 500GB!
),
flattened as (
    select
        extraction_date,
        value:"id"::string as coingecko_id,
        ...
    from parsed_json,
        lateral flatten(input => data) f
    {% if is_incremental() %}
        where extraction_date > (select max(extraction_date) from {{ this }})
    {% endif %}
)
```

**Problems:**
- Filter applied AFTER JSON parsing
- Reads ALL 500GB from source (no optimization)
- Parses JSON for ALL extraction_dates (wastes CPU)
- Flattens ALL extraction_dates (wastes memory)
- Only filters AFTER all processing is done

**Performance:**
- First run: ~30 minutes
- Subsequent runs: ~30 minutes (no improvement!)

---

## Summary: Exact Sequence

### **Incremental Run:**

1. **dbt checks if table exists** → `is_incremental() = true`
2. **dbt queries existing table** → `SELECT MAX(extraction_date) FROM target_table`
   - Fast query (uses clustering/index)
   - Result: `'2025-01-10'`
3. **dbt applies incremental filter to SOURCE** → `WHERE extraction_date > '2025-01-10'`
   - **CRITICAL**: This happens BEFORE any processing
   - Source table is filtered to only new extraction_dates
   - **Only ~500MB read from 500GB source** (massive reduction)
4. **JSON parsing** → Only parses JSON for filtered rows (~500MB)
   - **Avoids parsing 500GB of historical JSON**
5. **Flattening** → Only flattens new extraction_dates (~10,000 rows)
6. **dbt generates MERGE statement**:
   ```sql
   MERGE INTO target_table
   USING (new_rows) AS source
   ON target.coingecko_id = source.coingecko_id 
      AND target.extraction_date = source.extraction_date
   WHEN MATCHED THEN UPDATE ...
   WHEN NOT MATCHED THEN INSERT ...
   ```
7. **Snowflake executes MERGE**:
   - For each new row, checks if `(coingecko_id, extraction_date)` exists
   - If exists: Updates existing row
   - If not exists: Inserts new row
8. **Result**: Table updated with new extraction_date data

---

## Limitations & Considerations

### **1. Re-extractions of Same Date Are Not Picked Up**

**Problem:**
- If source has `extraction_date = '2025-01-10'` re-extracted with updated data
- Filter: `extraction_date > '2025-01-10'` → Does NOT include re-extracted '2025-01-10'
- **Result**: Re-extracted data is NOT processed

**Solution:**
- Use `extraction_date >= max(extraction_date)` instead of `>`
- Or use a different unique_key strategy (e.g., include timestamp)
- Or use `incremental_strategy="delete+insert"` for date partitions

### **2. Unique Key Must Match Filter Logic**

**Problem:**
- If unique_key is `["coingecko_id", "extraction_date"]`
- But filter is `extraction_date > max(extraction_date)`
- **New rows will always have extraction_date > max(existing)**
- **So new rows will NEVER match existing rows (always INSERT, never UPDATE)**

**This is CORRECT for this use case:**
- Each extraction_date represents a point-in-time snapshot
- We want to preserve historical snapshots (not update them)
- New extraction_date = new snapshot = new row

### **3. Merge Performance on Large Tables**

**Considerations:**
- Merge operation scans target table to find matches
- With 1.3M rows, merge is still fast (uses unique_key index)
- For very large tables (100M+ rows), consider partitioning/clustering
- Current clustering: `["extraction_date", "coingecko_id"]` helps merge performance

---

## Best Practices

1. **✅ Filter at source level** (before expensive operations like JSON parsing)
2. **✅ Use clustering** on filter columns (`extraction_date`) for fast filtering
3. **✅ Use clustering** on unique_key columns for fast merge matching
4. **✅ Choose unique_key carefully** - should match your business logic
5. **✅ Consider re-extraction scenarios** - do you want to update or preserve?

---

## Example: Performance Comparison

**Scenario**: 500GB source table, 130 days of data, new extraction every day

| Approach | First Run | Subsequent Runs | Source Reads |
|----------|-----------|-----------------|--------------|
| **Filter at source** (current) | 30 min | 2 min | 500GB → 500MB |
| **Filter after parsing** (wrong) | 30 min | 30 min | 500GB every time |
| **No incremental** (view) | N/A | 30 min every query | 500GB every query |

**Savings**: Filter at source reduces subsequent runs by **93%** (30 min → 2 min)

