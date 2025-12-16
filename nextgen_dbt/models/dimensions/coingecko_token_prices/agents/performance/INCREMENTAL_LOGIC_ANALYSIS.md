# Incremental Logic Analysis: dim_daily_token_prices

## Overview

This document analyzes the incremental processing strategy at each layer of the `dim_daily_token_prices` flow, from RAW → BRONZE → SILVER → GOLD. Understanding the incremental logic is critical for:
- **Performance**: Ensuring only new/changed data is processed
- **Data Quality**: Preventing duplicates and ensuring consistency
- **Debugging**: Understanding why certain rows are or aren't included
- **Legacy Comparison**: Understanding how NextGen incremental strategies compare to legacy implementations

---

## Legacy Incremental Strategies

### Legacy Approach: `fact_coingecko_token.sql`

**Materialization**: `view` (default - no config block)  
**Strategy**: No incremental logic - processes latest `extraction_date` only

**Note**: Legacy model has no `{{ config() }}` block, so it defaults to `view` materialization. Views are computed on every query, which means JSON parsing happens on every access.

**How It Worked**:
1. Gets `max(extraction_date)` from source
2. Processes only that extraction_date's data
3. Converts timestamps to dates and deduplicates using `row_number()`
4. Joins prices, market_caps, volumes, circulating_supply
5. **No incremental logic** - table is fully refreshed on every run

**Key Differences from NextGen**:
- ❌ **No incremental processing**: Legacy view is computed on every query
- ❌ **No historical preservation**: Only latest extraction_date is processed
- ❌ **JSON parsing on every query**: View materialization means JSON is parsed every time
- ✅ **Simple**: No incremental complexity to manage
- ⚠️ **Performance**: Parses JSON on every query (slow for large sources)

**Why Legacy Didn't Use Incrementals**:
- Legacy processed only the latest `extraction_date` (not historical dates)
- Each run would replace the entire table with new data
- No need to preserve historical snapshots in the main table
- Historical data was preserved in `fact_coingecko_token_date_adjusted_gold` (also a `table`, not incremental)

### Legacy Approach: `fact_coingecko_token_date_adjusted.sql`

**Materialization**: `table` (explicit in config)  
**Strategy**: No incremental logic - processes all dates from `fact_coingecko_token`

**How It Worked**:
1. Reads all dates from `fact_coingecko_token`
2. Self-joins with `dateadd('day', -1, t2.date)` to shift dates
3. Filters out problematic tokens (`x0`) and null prices
4. **No incremental logic** - table is fully refreshed on every run

**Key Differences from NextGen**:
- ❌ **No incremental processing**: Legacy table is fully refreshed every run
- ❌ **Self-join approach**: Uses `LEFT JOIN` with date shift (less efficient than `LEAD()`)
- ✅ **Simple**: No incremental complexity to manage

### Legacy Approach: Macros (e.g., `get_coingecko_price_with_latest`)

**Materialization**: N/A (macros generate SQL inline)  
**Strategy**: UNION of historical + latest snapshot, no incremental logic

**How It Worked**:
1. Historical prices: `SELECT * FROM fact_coingecko_token_date_adjusted_gold WHERE date < yesterday`
2. Latest snapshot: `SELECT * FROM fact_coingecko_token_realtime_data WHERE extraction_date > DATEADD('day', -1, SYSDATE())`
3. UNION both sources
4. **No incremental logic** - macros generate SQL that queries full tables

**Key Differences from NextGen**:
- ❌ **No incremental processing**: Macros query full tables every time
- ❌ **Runtime overhead**: SQL is generated and executed on every query
- ❌ **No caching**: Results are computed fresh on every macro call
- ✅ **Flexible**: Macros can be called with different parameters

### Incremental Predicates (Legacy Pattern)

**What Are Incremental Predicates?**

Incremental predicates are SQL expressions that dbt uses to optimize merge operations in Snowflake. They tell Snowflake which rows in the target table to check when merging new data.

**Syntax**:
```sql
{{ config(
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_predicates = [
        "DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -3, sysdate())"
    ]
) }}
```

**How They Work**:
1. dbt generates a `MERGE` statement with the predicate
2. Snowflake uses the predicate to limit the scan of the target table
3. Only rows matching the predicate are checked for matches
4. **Performance benefit**: Reduces the number of rows Snowflake needs to scan

**Example from Legacy**:
```sql
-- models/staging/ethereum/fact_ethereum_events.sql
incremental_predicates = [
    "DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -3, sysdate())"
]
```

**Why Use Predicates?**
- ✅ **Performance**: Reduces target table scan size (only checks recent rows)
- ✅ **Cost**: Lower compute costs for large tables
- ✅ **Efficiency**: Snowflake can use clustering/partitioning to optimize

**When NOT to Use Predicates**:
- ❌ If your incremental filter already limits the scan effectively
- ❌ If the predicate would exclude rows that need to be updated
- ❌ If the unique_key already provides sufficient filtering

**NextGen Approach**:
- NextGen models use date-based incremental filters in the SQL (`WHERE date >= dateadd(day, -3, max(date))`)
- This achieves similar performance without needing explicit predicates
- Predicates could be added for further optimization if needed

---

## Layer-by-Layer Analysis

### RAW Layer

#### `raw_coingecko_token_prices`
**Materialization**: `incremental` table  
**Unique Key**: `["coingecko_id", "timestamp_ms", "extraction_date"]`  
**Incremental Strategy**: `merge`  
**Clustering**: `["extraction_date", "coingecko_id"]`

**Incremental Filter Logic**:
```sql
{% if is_incremental() %}
    where extraction_date > (select max(extraction_date) from {{ this }})
{% endif %}
```

**How It Works**:
1. **First Run (Full Refresh)**: Processes ALL `extraction_date` values from source (280GB JSON)
2. **Subsequent Runs (Incremental)**: Only processes rows where `extraction_date > max(extraction_date)` in existing table
3. **Merge Strategy**: Uses `unique_key` to merge new rows, updating existing rows if they match

**Key Points**:
- ✅ **Optimization**: Filter applied at source level (in `parsed_json` CTE) to avoid parsing JSON for historical extractions
- ✅ **Audit Trail**: Includes `extraction_date` in unique key to preserve historical snapshots
- ✅ **Metadata**: Includes standardized metadata columns (extraction_date, coingecko_timestamp_ms, source_system, source_table, row_created_at)
- ⚠️ **Limitation**: Re-extractions of the same date are NOT picked up (see limitations section)

**Legacy Comparison**:
- **Legacy**: `fact_coingecko_token.sql` processed only `max(extraction_date)` (no historical preservation)
- **NextGen**: Preserves all `extraction_date` values in RAW for audit trail
- **Legacy**: No incremental logic (table was fully refreshed)
- **NextGen**: Incremental merge preserves historical data

**Example Scenario**:
- **Day 1**: Source has `extraction_date = '2025-01-01'` → RAW table gets all rows with `extraction_date = '2025-01-01'`
- **Day 2**: Source has `extraction_date = '2025-01-02'` → RAW table only processes rows with `extraction_date = '2025-01-02'`
- **Day 3**: Source has `extraction_date = '2025-01-03'` → RAW table only processes rows with `extraction_date = '2025-01-03'`

---

#### `raw_coingecko_token_market_caps`
**Materialization**: `incremental` table  
**Unique Key**: `["coingecko_id", "timestamp_ms", "extraction_date"]`  
**Incremental Strategy**: `merge`  
**Clustering**: `["extraction_date", "coingecko_id"]`

**Incremental Filter Logic**: Same as `raw_coingecko_token_prices`

**How It Works**: Identical to `raw_coingecko_token_prices` (same source, different JSON array)

**Legacy Comparison**:
- **Legacy**: `fact_coingecko_token.sql` processed market_caps in same model as prices
- **NextGen**: Separated into dedicated RAW model for modularity

---

#### `raw_coingecko_token_volumes`
**Materialization**: `incremental` table  
**Unique Key**: `["coingecko_id", "timestamp_ms", "extraction_date"]`  
**Incremental Strategy**: `merge`  
**Clustering**: `["extraction_date", "coingecko_id"]`

**Incremental Filter Logic**: Same as `raw_coingecko_token_prices`

**How It Works**: Identical to `raw_coingecko_token_prices` (same source, different JSON array)

**Legacy Comparison**:
- **Legacy**: `fact_coingecko_token.sql` processed volumes in same model as prices
- **NextGen**: Separated into dedicated RAW model for modularity

---

#### `raw_coingecko_token_circulating_supply`
**Materialization**: `incremental` table  
**Unique Key**: `["coingecko_id", "timestamp_ms", "extraction_date"]`  
**Incremental Strategy**: `merge`  
**Clustering**: `["extraction_date", "coingecko_id"]`

**Incremental Filter Logic**:
```sql
{% if is_incremental() %}
    where extraction_date > (select max(extraction_date) from {{ this }})
{% endif %}
```

**How It Works**:
1. **First Run (Full Refresh)**: Processes ALL `extraction_date` values from source (7.8GB JSON)
2. **Subsequent Runs (Incremental)**: Only processes rows where `extraction_date > max(extraction_date)` in existing table
3. **Merge Strategy**: Uses `unique_key` to merge new rows

**Legacy Comparison**:
- **Legacy**: `fact_coingecko_token.sql` processed circulating_supply from separate source with separate `max_extraction` CTE
- **NextGen**: Dedicated RAW model with same incremental pattern as other RAW models

---

#### `raw_coingecko_metrics_snapshots`
**Materialization**: `incremental` table  
**Unique Key**: `["coingecko_id", "extraction_date"]`  
**Incremental Strategy**: `merge`  
**Clustering**: `["extraction_date", "coingecko_id"]`

**Incremental Filter Logic**:
```sql
{% if is_incremental() %}
    where extraction_date > (select max(extraction_date) from {{ this }})
{% endif %}
```

**How It Works**:
1. **First Run (Full Refresh)**: Processes ALL `extraction_date` values from source (500GB JSON)
2. **Subsequent Runs (Incremental)**: Only processes rows where `extraction_date > max(extraction_date)` in existing table
3. **Merge Strategy**: Uses `unique_key` to merge new rows

**Legacy Comparison**:
- **Legacy**: No direct model - macros accessed `fact_coingecko_token_realtime_data` directly
- **NextGen**: Dedicated RAW model with incremental processing for performance

**Key Points**:
- ✅ **Performance**: Materialized as incremental table (not view) to avoid parsing 500GB JSON on every query
- ✅ **Snapshot Table**: Each `extraction_date` represents a point-in-time snapshot (not time-series)
- ⚠️ **Limitation**: Re-extractions of the same date are NOT picked up

---

### BRONZE Layer

#### `bronze_coingecko_token_prices`
**Materialization**: `incremental` table  
**Unique Key**: `["coingecko_id", "date"]`  
**Incremental Strategy**: `merge`  
**Clustering**: `["date", "coingecko_id"]`

**Incremental Filter Logic**:
```sql
-- Step 1: Filter to latest extraction_date from RAW
where extraction_date = (select max_date from max_extraction)

-- Step 2: Filter out rows already in Bronze table
{% if is_incremental() %}
    and (coingecko_id, date) not in (
        select coingecko_id, date from {{ this }}
    )
{% endif %}
```

**How It Works**:
1. **First Run (Full Refresh)**:
   - Gets `max(extraction_date)` from RAW table
   - Processes all rows from RAW where `extraction_date = max(extraction_date)`
   - Converts `timestamp_ms` to `date` and deduplicates using `row_number()` (takes oldest value per date)
   - Inserts all rows into Bronze table

2. **Subsequent Runs (Incremental)**:
   - Gets `max(extraction_date)` from RAW table
   - Processes rows from RAW where `extraction_date = max(extraction_date)` (newest extraction only)
   - Converts timestamps to dates and deduplicates
   - Filters out rows where `(coingecko_id, date)` already exists in Bronze table
   - Merges remaining rows using `unique_key`

**Key Points**:
- ✅ **Latest Extraction Only**: Only processes the most recent `extraction_date` from RAW (not all historical extractions)
- ✅ **Historical Dates Preserved**: Bronze preserves all historical dates (not just latest extraction_date)
- ✅ **Deduplication**: `row_number()` ensures one row per `(coingecko_id, date)` (takes oldest timestamp)
- ✅ **Metadata**: Includes standardized metadata columns (extraction_date, coingecko_timestamp_ms, source_system, source_table, row_created_at)
- ⚠️ **Important**: If CoinGecko updates prices for a date, the new row will replace the old one (same `unique_key`)

**Legacy Comparison**:
- **Legacy**: `fact_coingecko_token.sql` processed only latest `extraction_date` and used `row_number()` for deduplication
- **NextGen**: Same approach (latest extraction only, row_number() deduplication)
- **Legacy**: No incremental logic (table was fully refreshed)
- **NextGen**: Incremental merge preserves historical dates

**Example Scenario**:
- **Day 1**: RAW has `extraction_date = '2025-01-01'` with prices for dates 2025-01-01 through 2025-01-01
  - Bronze processes all dates and inserts them
- **Day 2**: RAW has `extraction_date = '2025-01-02'` with prices for dates 2025-01-01 through 2025-01-02
  - Bronze processes only `extraction_date = '2025-01-02'` rows
  - Bronze filters out dates that already exist (2025-01-01)
  - Result: Bronze table has all historical dates, but only processes new extraction_date

---

#### `bronze_coingecko_token_market_caps`
**Materialization**: `incremental` table  
**Unique Key**: `["coingecko_id", "date"]`  
**Incremental Strategy**: `merge`  
**Clustering**: `["date", "coingecko_id"]`

**Incremental Filter Logic**: Same as `bronze_coingecko_token_prices`

**How It Works**: Identical to `bronze_coingecko_token_prices` (same pattern, different metric)

**Legacy Comparison**:
- **Legacy**: `fact_coingecko_token.sql` processed market_caps in same model as prices
- **NextGen**: Separated into dedicated Bronze model for modularity

---

#### `bronze_coingecko_token_volumes`
**Materialization**: `incremental` table  
**Unique Key**: `["coingecko_id", "date"]`  
**Incremental Strategy**: `merge`  
**Clustering**: `["date", "coingecko_id"]`

**Incremental Filter Logic**: Same as `bronze_coingecko_token_prices`

**How It Works**: Identical to `bronze_coingecko_token_prices` (same pattern, different metric)

**Legacy Comparison**:
- **Legacy**: `fact_coingecko_token.sql` processed volumes in same model as prices
- **NextGen**: Separated into dedicated Bronze model for modularity

---

#### `bronze_coingecko_token_circulating_supply`
**Materialization**: `incremental` table  
**Unique Key**: `["coingecko_id", "date"]`  
**Incremental Strategy**: `merge`  
**Clustering**: `["date", "coingecko_id"]`

**Incremental Filter Logic**: Same as `bronze_coingecko_token_prices`

**How It Works**: Identical to `bronze_coingecko_token_prices` (same pattern, different metric)

**Legacy Comparison**:
- **Legacy**: `fact_coingecko_token.sql` processed circulating_supply from separate source with separate `max_extraction` CTE
- **NextGen**: Dedicated Bronze model with same incremental pattern as other Bronze models

---

#### `bronze_coingecko_token_combined`
**Materialization**: `incremental` table  
**Unique Key**: `["coingecko_id", "date"]`  
**Incremental Strategy**: `merge`  
**Clustering**: `["date", "coingecko_id"]`

**Incremental Filter Logic**:
```sql
{% if is_incremental() %}
    and p.date >= dateadd(day, -3, (select max(date) from {{ this }}))
{% endif %}
```

**How It Works**:
1. **First Run (Full Refresh)**:
   - Joins all bronze tables (prices, market_caps, volumes, circulating_supply) on `(coingecko_id, date)`
   - Applies business logic filters (e.g., filter out 'x0' token, null prices)
   - Inserts all rows into Bronze table

2. **Subsequent Runs (Incremental)**:
   - Joins all bronze tables
   - Applies business logic filters
   - **Date-based filter**: Only processes dates >= `dateadd(day, -3, max(date))` (3-day lookback)
   - Merges rows using `unique_key`

**Key Points**:
- ✅ **3-Day Lookback**: Reprocesses recent dates to catch updates from upstream bronze tables
- ✅ **Business Logic**: Combines all metrics and applies filters (matches legacy `fact_coingecko_token` output)
- ✅ **Metadata**: Propagates standardized metadata columns from upstream bronze tables (extraction_date, coingecko_timestamp_ms, source_system, source_table, row_created_at)
- ⚠️ **Important**: Date-based filter ensures we reprocess recent dates if upstream bronze tables were updated

**Legacy Comparison**:
- **Legacy**: `fact_coingecko_token.sql` combined all metrics in one model (no separate combined step)
- **NextGen**: Separated combination into dedicated Bronze model for modularity
- **Legacy**: No incremental logic (table was fully refreshed)
- **NextGen**: Incremental merge with 3-day lookback for updates

**Example Scenario**:
- **Day 1**: Bronze combined has prices for 2025-01-01 through 2025-01-10
- **Day 2**: Upstream bronze_prices table is updated with corrected prices for 2025-01-08
  - Bronze combined processes dates >= '2025-01-08' (3-day lookback from max date '2025-01-10')
  - Result: Bronze combined has updated prices for 2025-01-08

---

#### `bronze_coingecko_token_date_adjusted`
**Materialization**: `incremental` table  
**Unique Key**: `["coingecko_id", "date"]`  
**Incremental Strategy**: `merge`  
**Clustering**: `["date", "coingecko_id"]`

**Incremental Filter Logic**:
```sql
{% if is_incremental() %}
    and date >= dateadd(day, -3, (select max(date) from {{ this }}))
{% endif %}
```

**How It Works**:
1. **First Run (Full Refresh)**:
   - Applies `LEFT JOIN` with `dateadd('day', -1, t2.date)` to shift prices forward by one day (date adjustment logic)
   - Filters out problematic tokens (e.g., 'x0') and null prices
   - Inserts all rows into Bronze table

2. **Subsequent Runs (Incremental)**:
   - Applies `LEFT JOIN` with date shift
   - Filters out problematic tokens and null prices
   - **Date-based filter**: Only processes dates >= `dateadd(day, -3, max(date))` (3-day lookback)
   - **Excludes yesterday and today**: `and t1.date < dateadd(day, -1, to_date(sysdate()))` (matches legacy behavior)
   - Merges rows using `unique_key`

**Key Points**:
- ✅ **Date Adjustment**: Uses `LEFT JOIN` with `dateadd('day', -1, t2.date)` (EXACT REPLICATION of legacy logic)
- ✅ **3-Day Lookback**: Reprocesses recent dates to catch updates (LEFT JOIN requires next day's data)
- ✅ **Business Logic**: Shifts dates back one day to match user expectations (matches legacy logic exactly)
- ✅ **Historical Only**: Excludes yesterday and today during incremental runs (matches how legacy macros use this table)

**Legacy Comparison**:
- **Legacy**: `fact_coingecko_token_date_adjusted.sql` used self-join with `dateadd('day', -1, t2.date)` (lines 16-20)
- **NextGen**: EXACT REPLICATION - Uses same `LEFT JOIN` with `dateadd('day', -1, t2.date)` logic
- **Legacy**: No incremental logic (table was fully refreshed)
- **NextGen**: Incremental merge with 3-day lookback for updates, excludes yesterday/today during incremental

**Example Scenario**:
- **Day 1**: Bronze date_adjusted has shifted prices for 2025-01-01 through 2025-01-08 (historical dates only)
- **Day 2**: Upstream bronze_combined table is updated with new prices for 2025-01-09
  - Bronze date_adjusted processes dates >= '2025-01-06' (3-day lookback from max date '2025-01-08')
  - Excludes yesterday (2025-01-09) and today (2025-01-10) - these are handled by latest snapshot in Silver
  - LEFT JOIN requires next day's data, so processing recent dates ensures complete date-adjusted data
  - Result: Bronze date_adjusted has updated shifted prices for recent historical dates

---

#### `bronze_coingecko_latest_metric_snapshot`
**Materialization**: `incremental` table  
**Unique Key**: `["coingecko_id", "extraction_date"]`  
**Incremental Strategy**: `merge`  
**Clustering**: `["extraction_date", "coingecko_id"]`

**Incremental Filter Logic**:
```sql
-- Step 1: Filter to latest extraction_date from RAW
where extraction_date > dateadd('day', -1, sysdate())  -- EXACT REPLICATION: strict > (not >=) to match legacy
    and extraction_date = (select max_date from max_extraction)

-- Step 2: Filter out rows already in Bronze table
{% if is_incremental() %}
    and (coingecko_id, extraction_date) not in (
        select coingecko_id, extraction_date from {{ this }}
    )
{% endif %}
```

**How It Works**:
1. **First Run (Full Refresh)**:
   - Gets `max(extraction_date)` from RAW table
   - Filters RAW to `extraction_date = max(extraction_date)` AND `extraction_date > dateadd('day', -1, sysdate())` (strict `>`, not `>=`)
   - Applies data quality filters
   - Inserts all rows into Bronze table

2. **Subsequent Runs (Incremental)**:
   - Gets `max(extraction_date)` from RAW table
   - Filters RAW to latest extraction AND `extraction_date > dateadd('day', -1, sysdate())` (strict `>`, matches legacy exactly)
   - Applies data quality filters
   - Filters out rows where `(coingecko_id, extraction_date)` already exists in Bronze table
   - Merges remaining rows using `unique_key`

**Key Points**:
- ✅ **Latest Extraction Only**: Only processes the most recent `extraction_date` from RAW
- ✅ **24-Hour Window**: Only processes extractions from last 24 hours (yesterday and today)
- ✅ **Snapshot Table**: Each `extraction_date` represents a point-in-time snapshot (not time-series)
- ✅ **Metadata**: Includes standardized metadata columns (extraction_date, coingecko_last_updated, source_system, source_table, row_created_at)
- ⚠️ **Important**: This is a snapshot table - each extraction_date represents current state at that time
- ⚠️ **Note**: Uses `extraction_date > dateadd('day', -1, sysdate())` (strict `>`) to exactly match legacy filter logic

**Legacy Comparison**:
- **Legacy**: `fact_coingecko_token_realtime_data.sql` uses filter `extraction_date > DATEADD('day', -1, SYSDATE())` (strict `>`, not `>=`)
- **NextGen**: EXACT REPLICATION - Uses same filter `extraction_date > dateadd('day', -1, sysdate())` (strict `>`, not `>=`)
- **Legacy**: No incremental logic (macros queried full table)
- **NextGen**: Incremental merge preserves historical snapshots

**Example Scenario**:
- **Day 1**: RAW has `extraction_date = '2025-01-10 14:30:00'` (within last 24 hours)
  - Bronze processes this extraction and inserts it
- **Day 2**: RAW has `extraction_date = '2025-01-11 14:30:00'` (within last 24 hours)
  - Bronze processes only `extraction_date = '2025-01-11 14:30:00'` rows
  - Bronze filters out extractions that already exist
  - Result: Bronze table has latest snapshot data for recent extractions

---

### BRONZE Layer (Latest Snapshot Deduplication)

#### `bronze_coingecko_metric_snapshot_deduplicated`
**Materialization**: `incremental` table  
**Unique Key**: `["coingecko_id", "date"]`  
**Incremental Strategy**: `merge`  
**Clustering**: `["date", "coingecko_id"]`

**Incremental Filter Logic**:
```sql
{% if is_incremental() %}
    where (coingecko_id, date) not in (
        select coingecko_id, date from {{ this }}
    )
{% endif %}
```

**How It Works**:
1. **First Run (Full Refresh)**:
   - Groups bronze snapshot data by `coingecko_id` and applies aggregation functions (MAX for categorical, AVG for numeric)
   - Deduplicates to ensure one row per `coingecko_id` (handles cases where CoinGecko returns duplicate tokens)
   - Inserts all rows into Bronze table

2. **Subsequent Runs (Incremental)**:
   - Groups bronze snapshot data by `coingecko_id` and applies aggregations
   - Deduplicates
   - Filters out rows where `(coingecko_id, date)` already exists in Bronze table
   - Merges remaining rows using `unique_key`

**Key Points**:
- ✅ **Deduplication**: Groups by `coingecko_id` to handle duplicate tokens from CoinGecko
- ✅ **Aggregations**: MAX() for categorical fields, AVG() for numeric fields
- ✅ **Snapshot Table**: Each `date` represents a point-in-time state (not time-series)
- ✅ **Business Logic**: Deduplication is business logic (data quality fix) and belongs in Bronze per layer rules
- ✅ **Metadata**: Propagates standardized metadata columns from upstream (extraction_date, coingecko_last_updated, source_system, source_table, row_created_at)

**Legacy Comparison**:
- **Legacy**: No direct model - macros accessed `fact_coingecko_token_realtime_data` directly
- **NextGen**: Dedicated Bronze model with deduplication logic
- **Legacy**: Deduplication logic was in the source table (if any)
- **NextGen**: Explicit deduplication in Bronze layer (business logic per layer rules)

**Example Scenario**:
- **Day 1**: `bronze_coingecko_latest_metric_snapshot` has 2 rows for `bitcoin` on 2025-01-10 (duplicate from CoinGecko)
  - Bronze groups them and takes MAX(date), AVG(current_price), etc.
  - Result: Bronze has one row per `coingecko_id`

---

### SILVER Layer

---

#### `silver_coingecko_token_unified`
**Materialization**: `incremental` table  
**Unique Key**: `["coingecko_id", "date"]`  
**Incremental Strategy**: `merge`  
**Clustering**: `["date", "coingecko_id"]`

**Incremental Filter Logic**:
```sql
{% if is_incremental() %}
    where (coingecko_id, date) not in (
        select coingecko_id, date from {{ this }}
    )
{% endif %}
```

**How It Works**:
1. **First Run (Full Refresh)**:
   - Combines historical prices (from `bronze_date_adjusted`, dates < yesterday) and latest snapshot prices (yesterday + today)
   - Deduplicates using `max(price)` grouped by `(coingecko_id, date)` - if multiple prices exist, takes max
   - Inserts all rows into Silver table

2. **Subsequent Runs (Incremental)**:
   - Combines historical and latest snapshot prices
   - Deduplicates using `max(price)`
   - Filters out rows where `(coingecko_id, date)` already exists in Silver table
   - Merges remaining rows using `unique_key`

**Key Points**:
- ✅ **Unified Pricing**: Combines historical (date-adjusted) and latest snapshot prices
- ✅ **Deduplication**: Uses `UNION` (not UNION ALL) to match legacy deduplication behavior, then `max(price)` for safety
- ✅ **No Chain Context**: Pricing is by `coingecko_id` only (chain expansion happens in next model)
- ✅ **Metadata**: Propagates standardized metadata columns from upstream (extraction_date, coingecko_last_updated, source_system, source_table, row_created_at)

**Legacy Comparison**:
- **Legacy**: `get_coingecko_price_with_latest.sql` macro combined historical + latest snapshot with UNION (not UNION ALL)
- **NextGen**: EXACT REPLICATION - Uses UNION (not UNION ALL) to match legacy deduplication behavior
- **Legacy**: Macro generated SQL on every call (no caching)
- **NextGen**: Incremental table with merge strategy (efficient updates)
- **Note**: Latest snapshot deduplication is handled in Bronze layer (bronze_coingecko_metric_snapshot_deduplicated) per layer rules

**Example Scenario**:
- **Day 1**: Bronze date_adjusted has prices for 2025-01-01 through 2025-01-08
  - Latest snapshot has prices for 2025-01-09 and 2025-01-10
  - Silver combines them and deduplicates
  - Result: Silver has unified pricing for all dates

---

#### `silver_coingecko_token_unified_by_chain`
**Materialization**: `incremental` table  
**Unique Key**: `["coingecko_id", "chain", "date"]`  
**Incremental Strategy**: `merge`  
**Clustering**: `["date", "chain", "coingecko_id"]`

**Incremental Filter Logic**:
```sql
{% if is_incremental() %}
    where (p.coingecko_id, m.chain, p.date) not in (
        select coingecko_id, chain, date from {{ this }}
    )
{% endif %}
```

**How It Works**:
1. **First Run (Full Refresh)**:
   - Joins unified pricing (from `silver_coingecko_token_unified`) to `dim_chain_contract_addresses`
   - Expands pricing by chain (one price row × N chains = N rows with same price but different chain metadata)
   - Inserts all rows into Silver table

2. **Subsequent Runs (Incremental)**:
   - Joins unified pricing to `dim_chain_contract_addresses`
   - Expands by chain
   - Filters out rows where `(coingecko_id, chain, date)` already exists in Silver table
   - Merges remaining rows using `unique_key`

**Key Points**:
- ✅ **Chain Expansion**: Joins pricing to dimension table to add chain-specific metadata (contract_address, decimals, symbol)
- ✅ **Multi-Chain Support**: One price row becomes N rows (one per chain where token exists)
- ✅ **Dependency**: References `dim_chain_contract_addresses` (Gold layer) from Silver (acceptable for dimension enrichment)

**Legacy Comparison**:
- **Legacy**: `get_multiple_coingecko_price_with_latest.sql` macro joined `fact_coingecko_token_date_adjusted_gold` to `dim_coingecko_token_map`
- **NextGen**: Dedicated Silver model with same join logic
- **Legacy**: Macro generated SQL on every call (no caching)
- **NextGen**: Incremental table with merge strategy (efficient updates)

**Example Scenario**:
- **Day 1**: Unified pricing has `bitcoin` on 2025-01-10
  - `dim_chain_contract_addresses` has `bitcoin` on `ethereum`, `bsc`, and `polygon`
  - Silver creates 3 rows (one per chain) with same price but different contract_address/decimals/symbol
  - Result: Silver has chain-expanded pricing for all dates

---

### GOLD Layer

#### `dim_daily_chain_token_prices`
**Materialization**: `incremental` table  
**Unique Key**: `["date", "chain", "contract_address"]`  
**Incremental Strategy**: `merge`  
**Clustering**: `["date", "chain", "contract_address"]`

**Incremental Filter Logic**:
```sql
{% if is_incremental() %}
    where date >= dateadd(day, -3, (select max(date) from {{ this }}))
{% endif %}
```

**How It Works**:
1. **First Run (Full Refresh)**:
   - Selects from `silver_coingecko_token_unified_by_chain` (already has chain context)
   - Groups by `(date, chain, contract_address)` and applies `max()` aggregations (deduplication)
   - Drops `coingecko_id` to match legacy macro output pattern
   - Inserts all rows into Gold table

2. **Subsequent Runs (Incremental)**:
   - Selects from `silver_coingecko_token_unified_by_chain`
   - Groups by `(date, chain, contract_address)` and applies `max()` aggregations
   - **Date-based filter**: Only processes dates >= `dateadd(day, -3, max(date))` (3-day lookback)
   - Merges rows using `unique_key`

**Key Points**:
- ✅ **Deduplication**: Groups by `(date, chain, contract_address)` to ensure one row per key
- ✅ **3-Day Lookback**: Reprocesses recent dates to catch updates from upstream Silver table
- ✅ **Legacy Compatibility**: Drops `coingecko_id` to match legacy macro output pattern

**Legacy Comparison**:
- **Legacy**: `get_multiple_coingecko_price_with_latest.sql` macro joined and deduplicated with `max()`
- **NextGen**: Dedicated Gold model with same deduplication logic
- **Legacy**: Macro generated SQL on every call (no caching)
- **NextGen**: Incremental table with merge strategy (efficient updates)

**Example Scenario**:
- **Day 1**: Gold has prices for 2025-01-01 through 2025-01-10
- **Day 2**: Upstream Silver table is updated with corrected prices for 2025-01-08
  - Gold processes dates >= '2025-01-08' (3-day lookback from max date '2025-01-10')
  - Result: Gold has updated prices for 2025-01-08

---

#### `dim_daily_token_prices_by_id`
**Materialization**: `incremental` table  
**Unique Key**: `["date", "coingecko_id"]`  
**Incremental Strategy**: `merge`  
**Clustering**: `["date", "coingecko_id"]`

**Incremental Filter Logic**:
```sql
{% if is_incremental() %}
    where (coingecko_id, date) not in (
        select coingecko_id, date from {{ this }}
    )
{% endif %}
```

**How It Works**:
1. **First Run (Full Refresh)**:
   - Simple pass-through from `silver_coingecko_token_unified` (no transformations)
   - Inserts all rows into Gold table

2. **Subsequent Runs (Incremental)**:
   - Simple pass-through from `silver_coingecko_token_unified`
   - Filters out rows where `(coingecko_id, date)` already exists in Gold table
   - Merges remaining rows using `unique_key`

**Key Points**:
- ✅ **Simple Pass-Through**: No transformations - all business logic handled upstream in Silver
- ✅ **Coingecko_ID Lookups**: Provides pricing by `coingecko_id` (no chain context)
- ✅ **Legacy Replacement**: Replaces `get_coingecko_price_with_latest(coingecko_id)` macro

**Legacy Comparison**:
- **Legacy**: `get_coingecko_price_with_latest.sql` macro combined historical + latest snapshot with UNION
- **NextGen**: Dedicated Gold model with same output (simple pass-through from unified Silver)
- **Legacy**: Macro generated SQL on every call (no caching)
- **NextGen**: Incremental table with merge strategy (efficient updates)

**Example Scenario**:
- **Day 1**: Silver unified has prices for 2025-01-01 through 2025-01-10
  - Gold passes them through
  - Result: Gold has coingecko_id-level pricing for all dates

---

## Incremental Flow Summary

```
RAW (incremental by extraction_date)
  ↓ (filters to latest extraction_date)
BRONZE (incremental by unique_key, processes only latest extraction_date)
  ↓ (date-based filters with 3-day lookback)
SILVER (incremental by unique_key, combines sources and deduplicates)
  ↓ (date-based filters with 3-day lookback)
GOLD (incremental by unique_key, final deduplication and presentation)
```

**Key Insights**:
1. **RAW**: Preserves historical snapshots by including `extraction_date` in unique key
2. **BRONZE**: Only processes latest `extraction_date` (doesn't preserve historical extractions), but preserves all historical dates
3. **SILVER**: Combines historical and latest snapshot sources, then expands by chain
4. **GOLD**: Final deduplication and presentation layer

---

## Legacy vs NextGen Comparison Summary

### Incremental Strategy

| Aspect | Legacy | NextGen |
|--------|--------|---------|
| **Materialization** | `table` (full refresh) | `incremental` with `merge` |
| **Historical Preservation** | ❌ Only latest extraction_date | ✅ All extraction_dates in RAW, all dates in Bronze+ |
| **Incremental Logic** | ❌ None (full refresh) | ✅ Date-based filters with lookback |
| **Merge Strategy** | ❌ N/A (table replaced) | ✅ `merge` with `unique_key` |
| **Performance** | ❌ Processes all data every run | ✅ Only processes new/changed data |
| **Cost** | ❌ Higher (full refresh) | ✅ Lower (incremental) |

### Processing Approach

| Aspect | Legacy | NextGen |
|--------|--------|---------|
| **Date Adjustment** | Self-join with `dateadd('day', -1, t2.date)` | **EXACT REPLICATION** - Same `LEFT JOIN` with `dateadd('day', -1, t2.date)` |
| **Combination** | Single model with all metrics | Modular Bronze models + combination step |
| **Latest Snapshot** | Direct table access in macros | Dedicated RAW/Bronze/Silver models |
| **Chain Expansion** | Macro joins at query time | Silver model with incremental table |
| **Deduplication** | `row_number()` in single model | Explicit deduplication in Silver |
| **Metadata Columns** | Limited metadata | Standardized metadata (extraction_date, coingecko_timestamp_ms, source_system, source_table, row_created_at) |

### Performance Optimizations

| Aspect | Legacy | NextGen |
|--------|--------|---------|
| **JSON Parsing** | Parsed on every query (views) | Pre-parsed in incremental RAW tables |
| **Clustering** | ❌ None | ✅ `cluster_by` on key columns |
| **Incremental Filters** | ❌ None | ✅ Date-based filters with lookback |
| **Warehouse** | `ETHEREUM_LG` | `NEXT_GEN_XL` (larger for JSON parsing) |

---

## Potential Issues & Recommendations

### Issue 1: Re-extractions of Same Date Not Picked Up
**Problem**: RAW layer incremental filter `extraction_date > max(extraction_date)` doesn't include re-extracted dates.

**Impact**: 
- If source has `extraction_date = '2025-01-10'` re-extracted with updated data
- Filter: `extraction_date > '2025-01-10'` → Does NOT include re-extracted '2025-01-10'
- Result: Re-extracted data is NOT processed

**Recommendation**:
- ✅ **Current approach is acceptable**: Re-extractions are rare
- ⚠️ **Workaround**: Use full-refresh or manually delete rows for that extraction_date before re-running
- ⚠️ **Future consideration**: Could add `last_updated` timestamp to detect re-extractions

### Issue 2: Bronze Only Processes Latest Extraction
**Problem**: Bronze only processes `max(extraction_date)` from RAW, so historical extraction snapshots are not preserved in Bronze.

**Impact**: 
- If CoinGecko updates metadata for a token, the old metadata is lost in Bronze (but preserved in RAW)
- Historical extraction snapshots are not available in Bronze

**Recommendation**:
- ✅ **Current approach is correct**: We want latest metadata in Bronze, not historical snapshots
- ✅ **Historical data preserved**: RAW layer preserves all `extraction_date` snapshots if needed

### Issue 3: Date-Based Filters Require Lookback
**Problem**: Date-based incremental filters (3-day lookback) reprocess recent dates on every run.

**Impact**:
- If max(date) in table is '2025-01-10', processes dates >= '2025-01-07' on every run
- This ensures we catch updates, but processes more data than strictly necessary

**Recommendation**:
- ✅ **Current approach is correct**: 3-day lookback handles cases where upstream tables may have been updated
- ⚠️ **Consider optimization**: Could use row hashes to detect actual changes (future enhancement)

### Issue 4: Silver Has No Explicit Incremental Filter for Unified Model
**Problem**: `silver_coingecko_token_unified` processes all rows from upstream Bronze tables on every run (no explicit date filter).

**Impact**:
- If Bronze sends all rows (even unchanged ones), Silver will process them all
- However, merge strategy prevents duplicates

**Recommendation**:
- ✅ **Current approach is acceptable**: Bronze only sends new/changed rows, so Silver is efficient
- ⚠️ **Consider adding explicit filter**: Add date-based filter to Silver for clarity and performance

**Proposed Fix**:
```sql
{% if is_incremental() %}
    where date >= dateadd(day, -3, (select max(date) from {{ this }}))
{% endif %}
```

### Issue 5: LEFT JOIN Requires Next Day's Data
**Problem**: `bronze_coingecko_token_date_adjusted` uses `LEFT JOIN` with `dateadd('day', -1, t2.date)`, which requires next day's data.

**Impact**:
- If processing date '2025-01-10', LEFT JOIN needs data for '2025-01-11'
- If '2025-01-11' doesn't exist yet, date-adjusted price for '2025-01-10' will be NULL
- This matches legacy behavior exactly

**Recommendation**:
- ✅ **Current approach is correct**: 3-day lookback ensures we reprocess recent dates when new data arrives
- ✅ **Exact Legacy Match**: Uses same LEFT JOIN logic as legacy (exact replication)
- ✅ **Historical Only**: Excludes yesterday and today during incremental runs (matches how legacy macros use this table)
- ⚠️ **Note**: This is expected behavior - date-adjusted prices for the most recent date may be NULL until next day's data arrives

---

## Testing Incremental Logic

### Test 1: New Extraction Date in RAW
```sql
-- Insert new extraction_date into source
INSERT INTO PROD_LANDING.raw_coingecko_token_data (source_json, extraction_date, source_url)
VALUES ('{"prices": [[1640995200000, 50000]]}', '2025-01-10', 'https://pro-api.coingecko.com/api/v3/coins/bitcoin');

-- Run incremental
dbt run --select raw_coingecko_token_prices

-- Verify: Only new extraction_date rows are in RAW table
SELECT DISTINCT extraction_date FROM RAW.DIMENSIONS.raw_coingecko_token_prices ORDER BY extraction_date DESC LIMIT 5;
```

### Test 2: Updated Prices in RAW
```sql
-- Update prices for existing token (new extraction_date)
INSERT INTO PROD_LANDING.raw_coingecko_token_data (source_json, extraction_date, source_url)
VALUES ('{"prices": [[1640995200000, 51000]]}', '2025-01-10', 'https://pro-api.coingecko.com/api/v3/coins/bitcoin');

-- Run incremental
dbt run --select bronze_coingecko_token_prices

-- Verify: Bronze has updated prices (decimals changed from 50000 to 51000)
SELECT coingecko_id, date, token_price_usd 
FROM BRONZE.DIMENSIONS.bronze_coingecko_token_prices 
WHERE coingecko_id = 'bitcoin' AND date = '2022-01-01';
```

### Test 3: Date-Based Lookback
```sql
-- Ensure Bronze combined has prices for recent dates
-- Update upstream bronze_prices table with corrected prices for recent date
UPDATE BRONZE.DIMENSIONS.bronze_coingecko_token_prices
SET token_price_usd = 52000
WHERE coingecko_id = 'bitcoin' AND date = '2025-01-08';

-- Run incremental
dbt run --select bronze_coingecko_token_combined

-- Verify: Bronze combined has updated prices for recent date (3-day lookback)
SELECT coingecko_id, date, token_price_usd 
FROM BRONZE.DIMENSIONS.bronze_coingecko_token_combined 
WHERE coingecko_id = 'bitcoin' AND date = '2025-01-08';
```

### Test 4: Chain Expansion in Silver
```sql
-- Ensure unified pricing has bitcoin on 2025-01-10
-- Ensure dim_chain_contract_addresses has bitcoin on multiple chains
-- Run incremental
dbt run --select silver_coingecko_token_unified_by_chain

-- Verify: Silver has chain-expanded pricing (one row per chain)
SELECT coingecko_id, chain, date, price, contract_address 
FROM SILVER.DIMENSIONS.silver_coingecko_token_unified_by_chain 
WHERE coingecko_id = 'bitcoin' AND date = '2025-01-10';
```

---

## Summary

The incremental logic in `dim_daily_token_prices` is well-designed for the use case:
- ✅ **RAW**: Preserves historical snapshots by including `extraction_date` in unique key
- ✅ **BRONZE**: Processes only latest extraction_date (efficient), but preserves all historical dates
- ✅ **SILVER**: Combines historical and latest snapshot sources, then expands by chain
- ✅ **GOLD**: Final deduplication and presentation layer with date-based lookback

**Key Improvements over Legacy**:
1. **Incremental Processing**: NextGen uses incremental tables with merge strategy (legacy used full refresh)
2. **Historical Preservation**: NextGen preserves all extraction_dates in RAW and all dates in Bronze+ (legacy only kept latest)
3. **Performance**: NextGen only processes new/changed data (legacy processed all data every run)
4. **Modularity**: NextGen separates concerns into dedicated models (legacy combined everything)
5. **Exact Logic Replication**: NextGen uses same `LEFT JOIN` logic for date adjustment (exact match to legacy)
6. **Metadata Tracking**: NextGen includes standardized metadata columns (extraction_date, coingecko_timestamp_ms, source_system, source_table, row_created_at) for debugging and lineage

**Recommendations**:
1. Consider adding explicit date-based filter to `silver_coingecko_token_unified` for clarity
2. Monitor Bronze table size to ensure incremental logic is working correctly
3. Consider adding row hashes to detect actual changes (future enhancement)
4. Document re-extraction limitation in README for users

