# Macros Documentation

## Overview

The NextGen DBT project uses a set of macros to standardize incremental processing, chain filtering, and warehouse management. All macros are designed with the **safety buffer pattern**: predicates use `lookback_days + 1` while CTE filters use exact `lookback_days`, ensuring the target window is always slightly wider than the source selection.

---

## Macro Categories

| Category | Location | Purpose |
|----------|----------|---------|
| **Helpers** | `macros/helpers/` | Core utilities like `get_lookback_days()` |
| **Incremental Filters** | `macros/incremental/` | Date/hash-based filtering for incremental models |
| **Chain Combiners** | `macros/sql_operations/` | UNION ALL generation for unified tables |
| **Warehouse Management** | `macros/warehouse/` | Dynamic warehouse selection |
| **Operations** | `macros/operations/` | Filter parity testing |
| **Tests** | `macros/tests/` | Data validation tests (e.g., `compare_to_legacy`) |

---

## 0. Helper Macros

### get_lookback_days

**Location:** `macros/helpers/get_lookback_days.sql`

**Purpose:** Single source of truth for incremental lookback window. All models should use this instead of `var('lookback_days', 3)`.

```sql
{% set lookback_days = get_lookback_days() %}
```

**Parameters:**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `default_days` | int | 3 | Production default lookback |
| `test_mode_days` | int | 1 | Test mode default lookback |

**Priority Resolution:**

| Priority | Condition | Result |
|----------|-----------|--------|
| 1 | Explicit `--vars '{"lookback_days": N}'` | N days |
| 2 | `test_mode: true` | 1 day (pred: 2 days) |
| 3 | `--full-refresh` (no explicit vars) | `none` (all data) |
| 4 | Default | 3 days |

**Behavior by Command:**

| Command | `lookback_days` | CTE Filter | Predicate |
|---------|-----------------|------------|-----------|
| `dbt run` | 3 | 3 days | 4 days |
| `dbt run --vars '{"test_mode": true}'` | 1 | 1 day | 2 days |
| `dbt run --vars '{"lookback_days": 7}'` | 7 | 7 days | 8 days |
| `dbt run --full-refresh` | `none` | `1=1` (all) | `1=1` (all) |
| `dbt run --full-refresh --vars '{"lookback_days": 30}'` | 30 | 30 days | 31 days |
| `dbt run --full-refresh --vars '{"test_mode": true}'` | 1 | 1 day | 2 days |

**Important:** When `lookback_days` is `none`, all filter macros return `1=1` (no filtering).

**Why This Matters:**
- **Safe by default**: `--full-refresh` without vars loads all data (expected behavior)
- **Explicit control**: Passing `lookback_days` or `test_mode` overrides full-refresh default
- **Consistent**: One source of truth for date window across all macros

---

## 1. Predicate Filters (for `incremental_predicates` config)

These macros generate SQL for dbt's `incremental_predicates` configuration. They pre-filter the TARGET table before MERGE operations, reducing scans by 98%+.

**Key characteristics:**
- Use `dbt_internal_dest.` prefix (required by dbt)
- Use `return()` instead of printing (avoids recursion errors in config)
- Apply `lookback_days + 1` buffer for safety margin

### build_date_pred_filter

**Location:** `macros/incremental/build_date_pred_filter.sql`

**Purpose:** Simple date-based predicate for single-chain models. Returns `1=1` when `lookback_days` is `none` (full-refresh).

```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ]
) }}
```

**Parameters:**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `lookback_days` | int/none | 3 | Days to look back (adds +1 buffer), or `none` for all data |
| `date_column` | string | `'block_date'` | Date column to filter |

**Output (lookback_days=3):**
```sql
dbt_internal_dest.block_date >= dateadd(day, -4, sysdate())
```

**Output (lookback_days=none, i.e. --full-refresh):**
```sql
1=1
```

---

### build_chain_date_pred_filter

**Location:** `macros/incremental/build_chain_date_pred_filter.sql`

**Purpose:** Date predicate with forced chain reprocessing for unified tables.

```sql
{{ config(
    incremental_predicates=[
        build_chain_date_pred_filter(var('lookback_days', 3), var('force_full_chains', []))
    ]
) }}
```

**Parameters:**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `lookback_days` | int | required | Days to look back (adds +1 buffer) |
| `force_full_chains` | list | `[]` | Chain names to force full reprocess |

**Output (lookback_days=3, force_full_chains=["ethereum"]):**
```sql
dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()) OR dbt_internal_dest.chain IN ('ethereum')
```

---

### build_chain_event_date_pred_filter

**Location:** `macros/incremental/build_chain_event_date_pred_filter.sql`

**Purpose:** Date predicate with forced chain AND event reprocessing (for decoded_events).

```sql
{{ config(
    incremental_predicates=[
        build_chain_event_date_pred_filter(
            var('lookback_days', 3),
            var('force_full_chains', []),
            var('force_full_events', [])
        )
    ]
) }}
```

**Parameters:**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `lookback_days` | int | required | Days to look back (adds +1 buffer) |
| `force_full_chains` | list | `[]` | Chain names to force full reprocess |
| `force_full_events` | list | `[]` | topic_0 hashes to force full reprocess |

**Output (with forced event):**
```sql
dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()) OR dbt_internal_dest.topic_0 IN ('0xddf252...')
```

---

## 2. CTE Filters (for WHERE clauses in queries)

These macros generate SQL for filtering source data in CTEs. They use **exact lookback_days** (no buffer) because predicates already provide the safety margin.

**Key characteristics:**
- No `dbt_internal_dest.` prefix (used in regular SQL)
- Optional table alias support
- Return `1=1` when `lookback_days` is `none` (full-refresh)
- **No `is_incremental()` wrapper needed** - just call the macro directly

### build_date_cte_filter

**Location:** `macros/incremental/build_date_cte_filter.sql`

**Purpose:** Simple date filter for source CTEs. Returns `1=1` when `lookback_days` is `none`.

```sql
{% set lookback_days = get_lookback_days() %}

-- Simplified pattern: No is_incremental() wrapper needed
select * from {{ ref("bronze_ethereum_blocks") }}
where {{ build_date_cte_filter('block_date', lookback_days=lookback_days) }}
-- Returns date filter on incremental, 1=1 on full-refresh
```

**Parameters:**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `date_column` | string | `'block_date'` | Date column to filter |
| `lookback_days` | int/none | 3 | Days to look back (exact, no buffer), or `none` for all data |

**Output (lookback_days=3):**
```sql
block_date >= dateadd(day, -3, sysdate())
```

**Output (lookback_days=none, i.e. --full-refresh):**
```sql
1=1
```

---

### build_chain_date_cte_filter

**Location:** `macros/incremental/build_chain_date_cte_filter.sql`

**Purpose:** Date filter with forced chain support for unified table CTEs.

```sql
select * from {{ ref("gold_ethereum_events") }} gb
{% if is_incremental() %}
    where {{ build_chain_date_cte_filter(3, ["ethereum"], 'gb') }}
{% endif %}
```

**Parameters:**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `lookback_days` | int | required | Days to look back (exact, no buffer) |
| `force_full_chains` | list | `[]` | Chain names to force full reprocess |
| `table_alias` | string | `none` | Optional table alias prefix |

**Output (with alias and forced chain):**
```sql
gb.block_date >= dateadd(day, -3, sysdate())
OR gb.chain IN ('ethereum')
```

---

### build_chain_event_date_cte_filter

**Location:** `macros/incremental/build_chain_event_date_cte_filter.sql`

**Purpose:** Date filter with forced chain AND event support for decoded_events CTEs.

---

## 3. Hash-Based Filter

### build_hash_based_filter

**Location:** `macros/incremental/build_hash_based_filter.sql`

**Purpose:** Skip unchanged records using hash comparison. Critical for 90-95% efficiency gains. **Handles `is_incremental()` internally** - returns `1=1` when target doesn't exist.

```sql
{% set lookback_days = get_lookback_days() %}

-- Simplified pattern: No is_incremental() wrapper needed
select * from source_cte
where {{ build_hash_based_filter(
    ['transaction_hash', 'event_index'],
    hash_column='source_row_hash',
    lookback_days=lookback_days
) }}
-- Returns hash check on incremental, 1=1 on full-refresh
```

**Parameters:**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `unique_key_columns` | string/list | required | Unique key column(s) |
| `hash_column` | string | `'source_row_hash'` | Hash column name |
| `target_table` | ref | `this` | Target table for comparison |
| `date_column` | string | `'block_date'` | Date column for scoping |
| `lookback_days` | int | 3 | Days to look back (adds +1 buffer) |

**Output (is_incremental=true, lookback_days=3):**
```sql
(transaction_hash, event_index, source_row_hash) not in (
    select transaction_hash, event_index, source_row_hash
    from SILVER.ETHEREUM.silver_ethereum_events
    where block_date >= dateadd(day, -4, sysdate())
)
```

**Output (is_incremental=false, i.e. full-refresh or new table):**
```sql
1=1
```

**Note:** Uses `lookback_days + 1` buffer because it queries the TARGET table (like predicates). Returns `1=1` when `not is_incremental()` because target table doesn't exist.

---

## 4. Test Mode (via get_lookback_days)

Test mode functionality is now integrated into `get_lookback_days()`. **The separate `test_mode_filter` macro has been removed from the codebase.**

**Usage:**
```bash
# Test mode: 1-day lookback for quick dev runs
dbt run --select model --vars '{"test_mode": true}'

# Custom lookback (explicit always wins)
dbt run --select model --vars '{"lookback_days": 7}'
```

**How it works:**
- `test_mode: true` sets `lookback_days = 1` (predicate: 2 days)
- All filter macros respect this automatically
- No separate test filter needed in models

**Benefits over old test_mode_filter:**
- Consistent date bounds across predicates, CTEs, and hash filters
- No predicate/CTE mismatch issues
- Simpler model code (one pattern for all cases)

---

## 5. Chain Union Macro

### build_evm_union_all_sql

**Location:** `macros/sql_operations/build_evm_union_all_sql.sql`

**Purpose:** Generate UNION ALL queries for unified EVM fact tables with automatic new chain detection.

```sql
with unified_blocks as (
    {{ build_evm_union_all_sql('blocks') }}
)
select * from unified_blocks
```

**Parameters:**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `fact_type` | string | required | `'blocks'`, `'events'`, `'traces'`, or `'transactions'` |
| `lookback_days` | int | `var('lookback_days')` | Days to look back |
| `force_full_chains` | list | `var('force_full_chains')` | Chains to force full reprocess |

**Key Features:**
- ✅ Automatic new chain detection by querying target table's `chain` column
- ✅ New chains get full load (`where 1=1`)
- ✅ Existing chains get incremental load (date filter)
- ✅ No registry or external dependency
- ✅ Handles cold start gracefully
- ✅ Supports forced chain reprocessing

**Configuration in dbt_project.yml:**
```yaml
vars:
  evm_chains:
    - name: ethereum
      model_ref: gold_ethereum
      fact_types: ['blocks', 'transactions', 'events', 'traces']
    - name: kaia
      model_ref: gold_kaia
      fact_types: ['blocks', 'transactions', 'events', 'traces']
    - name: abstract
      model_ref: gold_abstract
      fact_types: ['blocks', 'transactions', 'events']  # No traces
```

---

## 6. Warehouse Management

### dynamic_warehouse_prehook

**Location:** `macros/warehouse/dynamic_warehouse_prehook.sql`

**Purpose:** Dynamically switch Snowflake warehouse based on run mode.

```sql
{{ config(
    pre_hook=[dynamic_warehouse_prehook('MY_SMALL_WH', 'MY_XL_WH')],
    ...
) }}
```

**Parameters:**

| Parameter | Type | Description |
|-----------|------|-------------|
| `small_warehouse` | string | Warehouse for incremental/test runs |
| `large_warehouse` | string | Warehouse for full refresh |

**Behavior:**

| Run Type | Warehouse |
|----------|-----------|
| `--vars '{"test_mode": true}'` | SMALL (always) |
| `--full-refresh --vars '{"test_mode": true}'` | SMALL |
| `--full-refresh` | LARGE |
| Normal incremental | SMALL |

---

## Safety Buffer Pattern

All filter macros follow a consistent safety buffer pattern:

| Filter Type | Buffer | Reason |
|-------------|--------|--------|
| **Predicates** (target) | `lookback_days + 1` | Wider window ensures edge records can match |
| **CTE filters** (source) | `lookback_days` (exact) | Predicates already provide safety margin |
| **Hash filters** (target) | `lookback_days + 1` | Queries target table, like predicates |

This design ensures:
- Source records at day boundary can always find matching target rows
- No missed records due to timing issues
- Predictable, prescriptive behavior using `sysdate()`

---

## Testing Filter Parity

Use the `test_incremental_pred_cte_buffer_parity` operation to verify predicate/CTE alignment:

```bash
# Default test
dbt run-operation test_incremental_pred_cte_buffer_parity

# With custom parameters
dbt run-operation test_incremental_pred_cte_buffer_parity --args '{"lookback_days": 7, "force_full_chains": ["ethereum"]}'
```

This outputs the actual SQL generated by both predicate and CTE macros, verifying they're correctly aligned.

---

## Common Patterns

### Bronze/Silver Layer (Single Chain) - Simplified Pattern

```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    materialized="incremental",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ]
) }}

with source_data as (
    select * from {{ ref("raw_ethereum_blocks") }}
    where {{ build_date_cte_filter('block_date', lookback_days=lookback_days) }}
    -- Returns date filter on incremental, 1=1 on full-refresh
)

select * from source_data
where {{ build_hash_based_filter('block_number', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on full-refresh
```

**Key improvements:**
- No `{% if is_incremental() %}` wrappers needed
- Macros handle all conditional logic internally
- `get_lookback_days()` handles `test_mode` and `--full-refresh` automatically

### Unified Layer (Multi-Chain)

```sql
{% set lookback_days = get_lookback_days() %}
{% set force_full_chains = var('force_full_chains', []) %}

{{ config(
    materialized="incremental",
    incremental_predicates=[
        build_chain_date_pred_filter(lookback_days, force_full_chains)
    ]
) }}

with unified_blocks as (
    {{ build_evm_union_all_sql('blocks', lookback_days, force_full_chains) }}
)

select * from unified_blocks
```

### Decoded Events (with event forcing)

```sql
{% set lookback_days = get_lookback_days() %}
{% set force_full_chains = var('force_full_chains', []) %}
{% set force_full_events = var('force_full_events', []) %}

{{ config(
    materialized="incremental",
    incremental_predicates=[
        build_chain_event_date_pred_filter(lookback_days, force_full_chains, force_full_events)
    ]
) }}
```

### Important: Only Use in Incremental Models

These macros are designed **exclusively for incremental models**. Do not use `get_lookback_days()` or filter macros in table/view materializations:

```sql
-- ❌ WRONG: Using date filter in a table materialization
{{ config(materialized="table") }}
select * from source
where {{ build_date_cte_filter('block_date', lookback_days=get_lookback_days()) }}
-- This would only load 3 days of data into the table!

-- ✅ CORRECT: Table materializations load all data
{{ config(materialized="table") }}
select * from source
```

---

## 7. Legacy Comparison Test

### Overview

The `compare_to_legacy` test validates data consistency between new Gold layer models and their corresponding legacy `fact_*` tables in `PC_DBT_DB.PROD`. This test is essential for ensuring data quality during chain migrations and bulk loads.

**Adding these tests is MANDATORY for all chain migrations.** Every gold model that has a corresponding legacy `FACT_*` table in `PC_DBT_DB.PROD` must have a `compare_to_legacy` test. See the Chain Migration Guide (Phase 7) for the step-by-step procedure.

**Location:** `macros/tests/test_compare_to_legacy.sql`

**Key Characteristics:**
- **Not run automatically** - Disabled by default during `dbt build` via `var('run_legacy_comparison', false)`
- **Must be explicitly enabled** - Triggered manually when adding new chains or performing bulk loads
- **Two comparison modes** - Row-level value comparison AND daily aggregate comparison
- **Informative output** - Detailed tables showing row counts, aggregate metrics, and mismatches
- **Debug queries on failure** - Prints ready-to-run Snowflake queries for investigating mismatches

---

### When to Run This Test

| Scenario | Should Run? | Command |
|----------|-------------|---------|
| Normal `dbt build` | ❌ No | N/A (disabled by default) |
| Adding a new chain | ✅ Yes | `dbt test --select tag:legacy_comparison --vars '{"run_legacy_comparison": true}'` |
| Bulk data load/backfill | ✅ Yes | Same as above |
| Schema changes to Gold models | ✅ Yes | Same as above |
| Regular incremental runs | ❌ No | N/A |

---

### Running the Test

```bash
# Run ALL legacy comparison tests
dbt test --select tag:legacy_comparison --vars '{"run_legacy_comparison": true}'

# Run test for a specific model
dbt test --select gold_ethereum_blocks --vars '{"run_legacy_comparison": true}'

# Run with custom lookback window (default: 3 days)
dbt test --select gold_ethereum_blocks --vars '{"run_legacy_comparison": true, "lookback_days": 7}'

# Run full scan (no lookback limit)
dbt test --select gold_ethereum_blocks --vars '{"run_legacy_comparison": true, "lookback_days": 0}'
```

---

### Parameters

The test accepts the following parameters in `schema.yml`:

| Parameter | Required | Type | Default | Description |
|-----------|----------|------|---------|-------------|
| `unique_key` | ✅ | string/list | - | Column(s) to join tables on (e.g., `[block_number]` or `[transaction_hash, event_index]`) |
| `legacy_table` | ✅ | string | - | Name of the legacy table in `PC_DBT_DB.PROD` (e.g., `fact_ethereum_blocks`) |
| `include_columns` | ✅ | list | `[]` | Columns to compare. If empty, no row-level comparison is done. |
| `column_mappings` | ❌ | dict | `{}` | Maps new column names to legacy names **only where they differ** (e.g., `miner: builder`). Columns with same name in both tables don't need mapping. |
| `aggregate_columns` | ❌ | list | `[]` | Columns to compare via daily SUM |
| `numeric_columns` | ❌ | list | `[]` | Columns to compare as numbers (strict equality, no varchar cast) |
| `timestamp_columns` | ❌ | list | `[]` | Columns to compare as timestamps (exact match, no varchar cast) |
| `lookback_days` | ❌ | int | 3 | Days to look back. Set to `0` or `null` for full table scan |
| `join_override` | ❌ | string | - | Custom SQL join condition for complex key scenarios |

**Type-Aware Comparison:**

| Column Type | Comparison Method |
|-------------|-------------------|
| `numeric_columns` | Direct numeric comparison (strict equality) |
| `timestamp_columns` | Direct timestamp comparison (exact match) |
| All others | VARCHAR comparison with NULL/empty string normalization |

---

### Row-Level vs Aggregate Comparison

The test performs **two types of comparisons**, both of which can cause test failure:

#### 1. Row-Level Comparison

Compares individual values for each overlapping row (matched by `unique_key`):

- **What it checks:** For rows that exist in BOTH tables, verifies that each column in `include_columns` has identical values
- **Failure condition:** The test **FAILS** if any row-level values differ between tables
- **Columns compared:** All columns in `include_columns` (except `unique_key` columns)
- **Type-aware:** Columns in `numeric_columns` use strict numeric comparison; columns in `timestamp_columns` use exact timestamp match; others use VARCHAR with NULL/empty normalization
- **Output:** Shows up to 10 example rows with the count AND names of mismatched columns per row

#### 2. Aggregate Comparison (STRICT)

Computes daily SUMs for specified numeric columns on overlapping rows:

- **What it checks:** Compares daily aggregate totals between new and legacy tables
- **Failure condition:** The test **FAILS** if any daily SUM differs (strict matching)
- **Columns compared:** Columns in `aggregate_columns`

**Why both?** Row-level catches individual data errors (wrong values), while aggregates catch systematic issues (missing data, duplicate processing, calculation errors).

---

### NULL and Empty String Handling

The test normalizes `NULL` and empty strings (`''`) to be equivalent:

| Scenario | Result |
|----------|--------|
| `NULL` vs `NULL` | ✅ OK |
| `''` vs `''` | ✅ OK |
| `NULL` vs `''` | ✅ OK (treated as equivalent) |
| `'value'` vs `'other_value'` | ❌ FAIL |
| `'value'` vs `NULL` | ❌ FAIL |
| `'value'` vs `''` | ❌ FAIL |

This prevents false positives from insignificant NULL/empty string differences between data sources.

---

### Adding the Test to a New Model

#### Step 1: Define the Legacy Table Source

Add the legacy table to `models/legacy_sources.yml`:

```yaml
sources:
  - name: LEGACY_PROD
    database: PC_DBT_DB
    schema: PROD
    tables:
      - name: fact_mychain_blocks
        description: "Legacy MyChain blocks table"
      - name: fact_mychain_transactions
        description: "Legacy MyChain transactions table"
      # Add all model types that exist in legacy
```

#### Step 2: Add the Test to schema.yml

Add the test configuration to the model's `schema.yml`. Use the Ethereum tests as a reference template:

```yaml
models:
  - name: gold_mychain_blocks
    description: "Gold layer for MyChain blocks"
    config:
      materialized: incremental
      database: GOLD
      schema: MYCHAIN
    tests:
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_mychain_blocks
          unique_key: [block_number]
          # Explicitly list columns to compare
          include_columns: [miner, block_hash, tx_count, gas_used, size, gas_limit, difficulty, block_timestamp]
          # Only map columns where names DIFFER between new and legacy
          column_mappings:
            miner: builder      # new 'miner' → legacy 'builder'
            block_hash: hash    # new 'block_hash' → legacy 'hash'
          # Columns for daily SUM comparison
          aggregate_columns: [tx_count, gas_used, size]
          # Type-aware comparison (optional but recommended)
          numeric_columns: [tx_count, gas_used, size, gas_limit, difficulty]
          timestamp_columns: [block_timestamp]
```

#### Step 3: Determine Column Configuration

Compare columns between the new Gold model and legacy table:

1. **Columns to compare:** Add to `include_columns`
2. **Different name in legacy:** Add mapping to `column_mappings` (e.g., `miner: builder`)
3. **Same name in both:** Just add to `include_columns`, no mapping needed
4. **Numeric columns:** Add to `numeric_columns` for strict equality comparison
5. **Timestamp columns:** Add to `timestamp_columns` for exact timestamp matching

**Tip:** Query both tables to see column differences:

```sql
-- New table columns
SELECT column_name FROM information_schema.columns 
WHERE table_schema = 'ETHEREUM' AND table_name = 'GOLD_ETHEREUM_BLOCKS';

-- Legacy table columns
SELECT column_name FROM information_schema.columns 
WHERE table_schema = 'PROD' AND table_name = 'FACT_ETHEREUM_BLOCKS';
```

---

### Using join_override for Complex Keys

Some models have unique keys that don't map directly between tables. Use `join_override` to specify custom join SQL.

**Example: Plasma Traces**

The legacy table has a compound `trace_id` string (`call_0x123..._0_5`), while the new table has separate columns:

```yaml
- name: gold_plasma_traces
  tests:
    - compare_to_legacy:
        tags: ['legacy_comparison']
        config:
          enabled: "{{ var('run_legacy_comparison', false) }}"
        legacy_table: fact_plasma_traces
        unique_key: [transaction_hash]  # Display purposes
        # Custom join: construct trace_id from type + transaction_hash + identifier
        # Legacy trace_id format: call_0x123..._0_5 (type_txhash_identifier)
        # New identifier format: [0,5] -> needs conversion to 0_5
        join_override: "LOWER(n.type) || '_' || n.transaction_hash || '_' || REPLACE(REPLACE(REPLACE(n.identifier, '[', ''), ']', ''), ',', '_') = l.trace_id"
        include_columns: [from_address, to_address, input, output, gas, gas_used, block_timestamp]
        aggregate_columns: [gas, gas_used]
        numeric_columns: [gas, gas_used]
        timestamp_columns: [block_timestamp]
```

**Note:** When using `join_override`:
- Use `n.` prefix for new table columns
- Use `l.` prefix for legacy table columns
- The `unique_key` is still used for display purposes in output

---

### Expected Output

#### Successful Test

```
╔════════════════════════════════════════════════════════════════════════════════╗
║           ETHEREUM BLOCKS - DAILY COMPARISON                                   ║
║     New: gold_ethereum_blocks vs Legacy: fact_ethereum_blocks                  ║
║                         Lookback: 3 days                                       ║
╚════════════════════════════════════════════════════════════════════════════════╝

📋 COLUMNS BEING COMPARED (row-level):
   • miner (new) → builder (legacy)
   • block_hash (new) → hash (legacy)

📊 AGGREGATE COLUMNS (daily sums - STRICT matching):
   • tx_count
   • gas_used
   • size

📊 ROW COUNTS
┌──────────────┬──────────┬──────────┬──────────┬──────────┐
│     DATE     │    NEW   │  LEGACY  │  OVERLAP │  STATUS  │
├──────────────┼──────────┼──────────┼──────────┼──────────┤
│  2026-01-19  │     7200 │     7200 │     7200 │    ✓     │
│  2026-01-20  │     7200 │     7200 │     7200 │    ✓     │
│  2026-01-21  │     7200 │     7200 │     7200 │    ✓     │
├──────────────┼──────────┼──────────┼──────────┼──────────┤
│    TOTAL     │    21600 │    21600 │    21600 │          │
└──────────────┴──────────┴──────────┴──────────┴──────────┘

📊 TX_COUNT (overlapping rows only) - STRICT
┌──────────────┬──────────────────┬──────────────────┬──────────┐
│     DATE     │       NEW        │      LEGACY      │  MATCH?  │
├──────────────┼──────────────────┼──────────────────┼──────────┤
│  2026-01-19  │          1250000 │          1250000 │    ✓     │
│  2026-01-20  │          1280000 │          1280000 │    ✓     │
│  2026-01-21  │          1230000 │          1230000 │    ✓     │
└──────────────┴──────────────────┴──────────────────┴──────────┘

📊 ROW-LEVEL MISMATCHES (up to 10 example rows)
╔════════════════════════════════════════════════════════════════════════════════╗
║  ✅ ALL ROW-LEVEL DATA MATCHES!                                                ║
╚════════════════════════════════════════════════════════════════════════════════╝

✅ VERIFIED: miner, block_hash columns across the same unique keys
   (block_number) in legacy and new tables have been verified and are correct.
```

#### Failed Test - Row-Level Mismatches

When row-level mismatches are found, the test shows up to 10 example rows with the count AND names of mismatched columns per row:

```
📊 ROW-LEVEL MISMATCHES (up to 10 example rows)
┌──────────────┬──────────────────────────────┬───────────┬────────────────────────────────────────┐
│     DATE     │          UNIQUE KEY          │ # COLUMNS │         MISMATCHED COLUMNS             │
├──────────────┼──────────────────────────────┼───────────┼────────────────────────────────────────┤
│  2026-01-20  │ 0x123abc..., 5               │     2     │ contract_address, topics               │
│  2026-01-20  │ 0x456def..., 12              │     1     │ data                                   │
│  2026-01-20  │ 0x789ghi..., 3               │     3     │ contract_address, topics, data         │
└──────────────┴──────────────────────────────┴───────────┴────────────────────────────────────────┘

🔍 DEBUG QUERIES (run in Snowflake to investigate):

-- 1. DIRECT LOOKUP (first 10 failing rows with mismatch flags):
SELECT
    g.transaction_hash,
    g.event_index,
    g.block_timestamp,
    g.contract_address AS gold_contract_address,
    l.contract_address AS legacy_contract_address,
    CASE WHEN ... THEN '❌' ELSE '✓' END AS contract_address_match,
    g.topics AS gold_topics,
    l.topics AS legacy_topics,
    CASE WHEN ... THEN '❌' ELSE '✓' END AS topics_match
FROM GOLD.ETHEREUM.gold_ethereum_events g
JOIN PC_DBT_DB.PROD.fact_ethereum_events l ON g.transaction_hash = l.transaction_hash AND g.event_index = l.event_index
WHERE g.transaction_hash IN ('0x123abc...', '0x456def...', '0x789ghi...');

-- 2. ALL MISMATCHES on 2026-01-20 (with mismatch flags):
SELECT
    g.transaction_hash,
    g.event_index,
    g.block_timestamp,
    g.contract_address AS gold_contract_address,
    l.contract_address AS legacy_contract_address,
    CASE WHEN ... THEN '❌' ELSE '✓' END AS contract_address_match
FROM GOLD.ETHEREUM.gold_ethereum_events g
JOIN PC_DBT_DB.PROD.fact_ethereum_events l ON g.transaction_hash = l.transaction_hash AND g.event_index = l.event_index
WHERE DATE(g.block_timestamp) = '2026-01-20'
  AND (COALESCE(NULLIF(g.contract_address::varchar, ''), '') != COALESCE(NULLIF(l.contract_address::varchar, ''), ''))
LIMIT 10;
```

#### Failed Test - Aggregate Mismatches

When aggregate mismatches are found on overlapping rows, the test fails with detailed output:

```
📊 TX_FEE (overlapping rows only) - STRICT
┌──────────────┬──────────────────┬──────────────────┬──────────┐
│     DATE     │       NEW        │      LEGACY      │  MATCH?  │
├──────────────┼──────────────────┼──────────────────┼──────────┤
│  2026-01-19  │          1250000 │          1250000 │    ✓     │
│  2026-01-20  │          1280000 │          1275000 │ ❌ FAIL  │
│  2026-01-21  │          1230000 │          1230000 │    ✓     │
└──────────────┴──────────────────┴──────────────────┴──────────┘

❌ AGGREGATE MISMATCH DETECTED - Test will FAIL
   The following aggregate columns have mismatches on overlapping rows:
   • 2026-01-20 | tx_fee: new=1280000, legacy=1275000
```

---

### Troubleshooting

#### 1. Type Mismatch in Joins

**Error:** `Numeric value 'call_0x...' is not recognized`

**Cause:** Joining columns with incompatible data types (e.g., numeric `trace_index` vs string `trace_id`)

**Solution:** Use `join_override` to construct matching values:

```yaml
join_override: "LOWER(n.type) || '_' || n.transaction_hash = l.trace_id"
```

---

#### 2. Missing Legacy Table

**Error:** `depends on a source named 'LEGACY_PROD.fact_xxx' which was not found`

**Cause:** Legacy table not defined in `legacy_sources.yml`

**Solution:** Add the table to `models/legacy_sources.yml`:

```yaml
sources:
  - name: LEGACY_PROD
    database: PC_DBT_DB
    schema: PROD
    tables:
      - name: fact_mychain_blocks
        description: "Legacy MyChain blocks table"
```

---

#### 3. Column Not Found

**Error:** `invalid identifier 'COLUMN_NAME'`

**Cause:** Column exists in one table but not the other, or typo in `column_mappings`

**Solution:**
- If column is new-only: Add to `exclude_columns`
- If typo: Fix the mapping in `column_mappings`
- Verify column names in both tables match your configuration

---

#### 4. Test Not Running

**Symptom:** `dbt build` doesn't run the comparison test, or test shows as "skipped"

**Cause:** Tests are disabled by default via `run_legacy_comparison: false`

**Solution:** Explicitly enable with `--vars`:

```bash
dbt test --select gold_ethereum_blocks --vars '{"run_legacy_comparison": true}'
```

---

#### 5. Ambiguous Column Name

**Error:** `ambiguous column name 'BLOCK_NUMBER'`

**Cause:** Column referenced without table alias in a JOIN context

**Solution:** This usually indicates a bug in the macro or the column needs to be in `exclude_columns`. If you encounter this, add the column to `exclude_columns` and report the issue.

---

### Best Practices

1. **Use Ethereum as a template** - When adding tests for new chains, copy the Ethereum configuration and adjust column mappings as needed

2. **Run after bulk loads** - Always run legacy comparison tests after backfills or bulk data loads

3. **Start with short lookback** - Use `lookback_days: 1` for initial debugging, then expand to full scan (`lookback_days: 0`) for complete validation

4. **Document column differences** - If legacy has columns the new table doesn't, note them in your PR for review

5. **Check debug queries carefully** - When tests fail, use the printed Snowflake queries to investigate root causes before making changes

---

## Related Documentation

- [ARCHITECTURE.md](./ARCHITECTURE.md) - System architecture and layer details
- [DESIGN_DECISIONS.md](./DESIGN_DECISIONS.md) - Why these patterns were chosen
- [OVERVIEW.md](./OVERVIEW.md) - Key features and capabilities
