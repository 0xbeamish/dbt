# Macros Documentation

## Overview

The NextGen DBT project uses a set of macros to standardize incremental processing, chain filtering, and warehouse management. All macros are designed with the **safety buffer pattern**: predicates use `lookback_days + 1` while CTE filters use exact `lookback_days`, ensuring the target window is always slightly wider than the source selection.

---

## Macro Categories

| Category | Location | Purpose |
|----------|----------|---------|
| **Helpers** | `macros/helpers/` | Core utilities like `get_lookback_days()` |
| **Incremental Filters** | `macros/incremental/` | Date/hash-based filtering for incremental models |
| **Chain Combiners** | `macros/combine_chains/` | UNION ALL generation for unified tables |
| **Warehouse Management** | `macros/warehouse/` | Dynamic warehouse selection |
| **Operations** | `macros/operations/` | Testing and validation |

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

Test mode functionality is now integrated into `get_lookback_days()`. **The separate `test_mode_filter` macro is deprecated.**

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

**Location:** `macros/combine_chains/build_evm_union_all_sql.sql`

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

Use the `test_filter_parity` operation to verify predicate/CTE alignment:

```bash
# Default test
dbt run-operation test_filter_parity

# With custom parameters
dbt run-operation test_filter_parity --args '{"lookback_days": 7, "force_full_chains": ["ethereum"]}'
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

## Related Documentation

- [ARCHITECTURE.md](./ARCHITECTURE.md) - System architecture and layer details
- [DESIGN_DECISIONS.md](./DESIGN_DECISIONS.md) - Why these patterns were chosen
- [OVERVIEW.md](./OVERVIEW.md) - Key features and capabilities
