# Macros Documentation

## Overview

The NextGen DBT project uses a set of macros to standardize incremental processing, chain filtering, and warehouse management. All macros are designed with the **safety buffer pattern**: predicates use `lookback_days + 1` while CTE filters use exact `lookback_days`, ensuring the target window is always slightly wider than the source selection.

---

## Macro Categories

| Category | Location | Purpose |
|----------|----------|---------|
| **Incremental Filters** | `macros/incremental/` | Date/hash-based filtering for incremental models |
| **Chain Combiners** | `macros/combine_chains/` | UNION ALL generation for unified tables |
| **Warehouse Management** | `macros/warehouse/` | Dynamic warehouse selection |
| **Operations** | `macros/operations/` | Testing and validation |

---

## 1. Predicate Filters (for `incremental_predicates` config)

These macros generate SQL for dbt's `incremental_predicates` configuration. They pre-filter the TARGET table before MERGE operations, reducing scans by 98%+.

**Key characteristics:**
- Use `dbt_internal_dest.` prefix (required by dbt)
- Use `return()` instead of printing (avoids recursion errors in config)
- Apply `lookback_days + 1` buffer for safety margin

### build_date_pred_filter

**Location:** `macros/incremental/build_date_pred_filter.sql`

**Purpose:** Simple date-based predicate for single-chain models.

```sql
{{ config(
    incremental_predicates=[
        build_date_pred_filter(var('lookback_days', 3), 'block_date')
    ]
) }}
```

**Parameters:**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `lookback_days` | int | 3 | Days to look back (adds +1 buffer) |
| `date_column` | string | `'block_date'` | Date column to filter |

**Output (lookback_days=3):**
```sql
dbt_internal_dest.block_date >= dateadd(day, -4, sysdate())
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
- Do NOT check `is_incremental()` - caller must handle this

### build_date_cte_filter

**Location:** `macros/incremental/build_date_cte_filter.sql`

**Purpose:** Simple date filter for source CTEs.

```sql
select * from {{ ref("bronze_ethereum_blocks") }}
{% if is_incremental() %}
    where {{ build_date_cte_filter('block_date', lookback_days=3) }}
{% endif %}
```

**Parameters:**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `date_column` | string | `'block_date'` | Date column to filter |
| `lookback_days` | int | 3 | Days to look back (exact, no buffer) |

**Output:**
```sql
block_date >= dateadd(day, -3, sysdate())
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

**Purpose:** Skip unchanged records using hash comparison. Critical for 90-95% efficiency gains.

```sql
select * from source_cte
{% if is_incremental() %}
    where {{ build_hash_based_filter(
        ['transaction_hash', 'event_index'],
        hash_column='source_row_hash',
        lookback_days=3
    ) }}
{% endif %}
```

**Parameters:**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `unique_key_columns` | string/list | required | Unique key column(s) |
| `hash_column` | string | `'source_row_hash'` | Hash column name |
| `target_table` | ref | `this` | Target table for comparison |
| `date_column` | string | `'block_date'` | Date column for scoping |
| `lookback_days` | int | 3 | Days to look back (adds +1 buffer) |

**Output:**
```sql
(transaction_hash, event_index, source_row_hash) not in (
    select transaction_hash, event_index, source_row_hash
    from SILVER.ETHEREUM.silver_ethereum_events
    where block_date >= dateadd(day, -4, sysdate())
)
```

**Note:** Uses `lookback_days + 1` buffer because it queries the TARGET table (like predicates).

---

## 4. Test Mode Filter

### test_mode_filter

**Location:** `macros/incremental/test_mode_filter.sql`

**Purpose:** Limit data to recent dates during development/testing.

```sql
select * from source_table
where {{ test_mode_filter(timestamp_column='block_timestamp', lookback_days=14) }}
```

**Parameters:**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `timestamp_column` | string | `'block_timestamp'` | Timestamp/date column |
| `lookback_days` | int | 14 | Days to include in test mode |

**Behavior:**

| Mode | Output |
|------|--------|
| `test_mode=false` | `1=1` (no filtering) |
| `test_mode=true` | `block_timestamp >= dateadd(day, -14, current_date) and block_timestamp < current_date` |
| `test_mode=true` + custom dates | Uses `test_start_date` and `test_end_date` vars |

**Usage:**
```bash
# Default test mode (last 14 days)
dbt run --select model --vars '{"test_mode": true}'

# Custom date range
dbt run --select model --vars '{"test_mode": true, "test_start_date": "2024-12-01", "test_end_date": "2024-12-08"}'
```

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

### Bronze/Silver/Gold Layer (Single Chain)

```sql
{% set lookback_days = var('lookback_days', 3) %}

{{ config(
    materialized="incremental",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ]
) }}

select * from {{ ref("bronze_ethereum_blocks") }}
{% if is_incremental() %}
    where {{ build_date_cte_filter('block_date', lookback_days) }}
    and {{ build_hash_based_filter('block_number', lookback_days=lookback_days) }}
{% endif %}
```

### Unified Layer (Multi-Chain)

```sql
{% set lookback_days = var('lookback_days', 3) %}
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
{% set lookback_days = var('lookback_days', 3) %}
{% set force_full_chains = var('force_full_chains', []) %}
{% set force_full_events = var('force_full_events', []) %}

{{ config(
    materialized="incremental",
    incremental_predicates=[
        build_chain_event_date_pred_filter(lookback_days, force_full_chains, force_full_events)
    ]
) }}
```

---

## Related Documentation

- [ARCHITECTURE.md](./ARCHITECTURE.md) - System architecture and layer details
- [DESIGN_DECISIONS.md](./DESIGN_DECISIONS.md) - Why these patterns were chosen
- [OVERVIEW.md](./OVERVIEW.md) - Key features and capabilities
