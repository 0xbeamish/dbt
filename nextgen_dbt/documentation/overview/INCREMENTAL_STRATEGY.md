# Incremental Processing Strategy Guide

This document provides practical guidance for implementing and maintaining incremental processing across the NextGen DBT pipeline. Use this as a reference when creating new models or troubleshooting incremental behavior.

---

## Quick Reference: Filtering Strategy by Layer

| Layer | Strategy | Predicate Macro | CTE Macro | Lookback |
|-------|----------|-----------------|-----------|----------|
| **RAW** | Date-based | `build_date_pred_filter` | `build_date_cte_filter` | 3 days |
| **BRONZE** | Date + Hash | `build_date_pred_filter` | `build_date_cte_filter` + `build_hash_based_filter` | 3 days |
| **SILVER** | Date + Hash | `build_date_pred_filter` | `build_date_cte_filter` + `build_hash_based_filter` | 3 days |
| **GOLD** | Incremental (merge) | `build_date_pred_filter` | `build_date_cte_filter` + `build_hash_based_filter` | 3 days |
| **UNIFIED** | Chain-Aware | `build_chain_date_pred_filter` | `build_evm_union_all_sql` | 3 days |
| **CORE** | Chain-Event | `build_chain_event_date_pred_filter` | `build_chain_event_date_cte_filter` | 3 days |

**Key Design:**
- Use `get_lookback_days()` to get the effective lookback (handles test_mode and full-refresh)
- Gold layer is materialized as **incremental (merge)** with hash-based change detection via `build_hash_based_filter()`
- All filters use `sysdate()` for predictable, prescriptive behavior
- **No `is_incremental()` wrappers needed** - macros handle this internally

---

## Lookback Days: Single Source of Truth

All models use `get_lookback_days()` to determine the effective lookback window:

```sql
{% set lookback_days = get_lookback_days() %}
```

**Behavior by command:**

| Command | `lookback_days` | Behavior |
|---------|-----------------|----------|
| `dbt run` | 3 | Normal incremental (3-day window) |
| `dbt run --vars '{"test_mode": true}'` | 1 | Quick dev run (1-day window) |
| `dbt run --vars '{"lookback_days": 7}'` | 7 | Custom window (explicit wins) |
| `dbt run --full-refresh` | `none` | All data (table recreated) |
| `dbt run --full-refresh --vars '{"lookback_days": 30}'` | 30 | Limited full refresh (30 days) |
| `dbt run --full-refresh --vars '{"test_mode": true}'` | 1 | Quick full refresh (1 day) |

When `lookback_days` is `none`, all filter macros return `1=1` (no filtering).

---

## Core Concepts

### Safety Buffer Pattern

All macros follow a consistent safety buffer pattern:

| Filter Location | Buffer | Why |
|----------------|--------|-----|
| **Predicates** (target table) | `lookback_days + 1` | Ensures edge records can match |
| **CTE filters** (source data) | `lookback_days` (exact) | Predicates provide safety margin |
| **Hash filters** (target table) | `lookback_days + 1` | Queries target, like predicates |

**Example with lookback_days=3:**
- Predicate: `block_date >= dateadd(day, -4, sysdate())`
- CTE filter: `block_date >= dateadd(day, -3, sysdate())`

### Why sysdate()?

All macros use `sysdate()` instead of `max(date) from target` because:
- **Predictable**: Same behavior regardless of target table state
- **Prescriptive**: Data pipeline behavior is explicit
- **Fast**: No subquery to scan target table
- **Safe**: No "time bomb" issues with stale data

---

## Strategy 1: Date-Based Filtering (RAW Layer)

### When to Use
- **RAW layer:** First ingestion from external sources
- **When:** No hash available yet

### Implementation

```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_timestamp')
    ]
) }}

select *
from {{ source("ETHEREUM_FLIPSIDE", "fact_blocks") }}
where {{ build_date_cte_filter('block_timestamp', lookback_days=lookback_days) }}
-- Returns date filter on incremental, 1=1 on full-refresh
```

### How It Works

**Full Refresh (`--full-refresh` with no vars):**
```sql
-- lookback_days = none, all macros return 1=1
where 1=1
```

**Incremental Run:**
```sql
-- Predicate scans: block_timestamp >= sysdate() - 4 days (target)
-- CTE filters: block_timestamp >= sysdate() - 3 days (source)
```

**Test Mode (`--vars '{"test_mode": true}'`):**
```sql
-- Predicate scans: block_timestamp >= sysdate() - 2 days (target)
-- CTE filters: block_timestamp >= sysdate() - 1 day (source)
```

### Pros & Cons

| Pros | Cons |
|------|------|
| ✅ Simple implementation | ❌ Reprocesses ALL records in window |
| ✅ Fast (no hash computation) | ❌ Less efficient than hash-based |
| ✅ Works with any unique key | ❌ Can't detect changes outside window |
| ✅ No `is_incremental()` wrappers | |

---

## Strategy 2: Hash-Based Filtering (BRONZE/SILVER)

### When to Use
- **BRONZE layer:** First transformation, computing hash
- **SILVER layer:** Enrichment, may recompute hash
- **Goal:** Skip unchanged records (90-95% efficiency gain)

### Implementation

```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    materialized="incremental",
    unique_key=["block_date", "transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["ingested_at"]
) }}

with raw_events as (
    select * from {{ ref("raw_ethereum_events") }}
    where {{ build_date_cte_filter('block_timestamp', lookback_days=lookback_days) }}
    -- Returns date filter on incremental, 1=1 on full-refresh
),

chain_assignment as (
    select artemis_chain_id, chain, vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'ethereum' and is_current = true
),

events_with_hash as (
    select
        e.*,
        c.artemis_chain_id,
        c.chain,
        c.vm_type,
        date(e.block_timestamp) as block_date,
        md5(concat_ws('|',
            coalesce(lower(e.contract_address), ''),
            coalesce(e.topic_0, ''),
            coalesce(e.data, '')
        )) as source_row_hash
    from raw_events e
    cross join chain_assignment c
)

select * from events_with_hash
where {{ build_hash_based_filter(
    ['transaction_hash', 'event_index'],
    hash_column='source_row_hash',
    lookback_days=lookback_days
) }}
-- Returns hash check on incremental, 1=1 on full-refresh
```

### How It Works

1. **Date Filter (CTE):** Reduces source scan to 3-day window
2. **Hash Filter:** Skips records where (unique_key, hash) already exists
3. **Predicate:** Pre-filters target table before MERGE

**Performance Impact (Ethereum example):**
- Records in window: 3M (3 days)
- Changed records: ~30K (1%)
- **Skip rate: 99%**

### Hash Computation Rules

| Include | Exclude |
|---------|---------|
| Contract addresses | Block number |
| Topic data | Block timestamp |
| Event data | Transaction hash |
| Gas/value fields | Event index |
| Status fields | ingested_at, updated_at |

---

## Strategy 3: Chain-Aware Filtering (UNIFIED Layer)

### When to Use
- **UNIFIED layer:** Cross-chain UNION ALL tables
- **Goal:** New chains get full load, existing chains get incremental

### Implementation

```sql
{% set lookback_days = get_lookback_days() %}
{% set fully_backfill_chains = var('fully_backfill_chains', []) %}

{{ config(
    materialized="incremental",
    unique_key=["block_date", "transaction_hash", "artemis_chain_id"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_chain_date_pred_filter(lookback_days, fully_backfill_chains),
        "dbt_internal_dest.chain in (select distinct chain from dbt_internal_source)"
    ],
    cluster_by=["artemis_chain_id", "block_date"]
) }}

with unified_transactions as (
    {{ build_evm_union_all_sql('transactions', lookback_days, fully_backfill_chains) }}
)

select
    block_number,
    block_timestamp,
    block_date,
    transaction_hash,
    -- ... other columns
    artemis_chain_id,
    chain,
    vm_type,
    source_system
from unified_transactions
```

### How It Works

The `build_evm_union_all_sql` macro:
1. Queries target table for existing chains (`select distinct chain from {{ this }}`)
2. For each chain in config:
   - **New chain** (not in target): `where 1=1` (full load)
   - **Existing chain** (in target): `where block_date >= sysdate() - 3 days`
   - **Forced chain**: `where 1=1` (full reload)

**Adding New Chains:**
Add an entry to `macros/config/evm_chains_config.sql`:
```python
{'name': 'base', 'model_ref': 'gold_base', 'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'traces', 'transactions']}
```

---

## Strategy 4: Event-Aware Filtering (CORE Layer)

### When to Use
- **fact_evm_decoded_events:** Event decoding with UDF
- **Goal:** Force reprocess specific chains OR specific event types

### Implementation

```sql
{% set lookback_days = get_lookback_days() %}
{% set fully_backfill_chains = var('fully_backfill_chains', []) %}
{% set fully_backfill_events = var('fully_backfill_events', []) %}

{{ config(
    materialized="incremental",
    incremental_predicates=[
        build_chain_event_date_pred_filter(lookback_days, fully_backfill_chains, fully_backfill_events)
    ]
) }}

-- Filter source events
with events as (
    select * from {{ ref("fact_evm_events") }}
    {% if is_incremental() %}
        where {{ build_chain_event_date_cte_filter(lookback_days, fully_backfill_chains, fully_backfill_events) }}
    {% endif %}
)
```

### Force Reprocessing

```bash
# Force reprocess Ethereum chain
dbt run --select fact_evm_decoded_events \
  --vars '{"fully_backfill_chains": ["ethereum"]}'

# Force reprocess Transfer events
dbt run --select fact_evm_decoded_events \
  --vars '{"fully_backfill_events": ["0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef"]}'
```

---

## Gold Layer: Incremental (Merge)

Gold layer uses `materialized="incremental"` with `incremental_strategy="merge"` and hash-based change detection:

```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    materialized="incremental",
    incremental_strategy="merge",
    unique_key=["block_date", "transaction_hash"],
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    database="GOLD",
    schema="ETHEREUM"
) }}

select * from {{ ref("silver_ethereum_transactions") }}
where {{ build_date_cte_filter('block_date', lookback_days=lookback_days) }}
  and {{ build_hash_based_filter('transaction_hash', lookback_days=lookback_days) }}
```

**Key characteristics:**
- Hash-based change detection via `build_hash_based_filter()`
- Column definitions centralized via `gold_columns()` / `gold_schema()` macros
- Schema consistency enforced across all chains
- Clustering by `block_date`

---

## Troubleshooting

### Issue: Incremental not filtering (full load every time)

**Common Causes:**

1. **Not using `get_lookback_days()`:**
```sql
-- ❌ Wrong (hardcoded default)
{% set lookback_days = var('lookback_days', 3) %}

-- ✅ Correct (respects test_mode and full-refresh)
{% set lookback_days = get_lookback_days() %}
```

2. **Wrong unique_key:**
```sql
-- ❌ Wrong (includes hash)
unique_key=["transaction_hash", "source_row_hash"]

-- ✅ Correct
unique_key=["transaction_hash", "event_index"]
```

3. **Using filter macros in non-incremental models:**
```sql
-- ❌ Wrong (table materialization with date filter = only 3 days!)
{{ config(materialized="table") }}
select * from source
where {{ build_date_cte_filter('block_date', lookback_days=lookback_days) }}

-- ✅ Correct (table materializations should not use these macros)
{{ config(materialized="table") }}
select * from source
```

### Issue: Hash filter not skipping records

**Common Causes:**

1. **Hash includes unstable fields:**
```sql
-- ❌ Wrong
md5(concat_ws('|', field1, current_timestamp))

-- ✅ Correct
md5(concat_ws('|', field1, field2))
```

2. **Missing date scope in hash filter:**
```sql
-- ❌ Wrong (scans entire target)
where (pk, hash) not in (select pk, hash from {{ this }})

-- ✅ Correct (date-scoped, with lookback_days)
where {{ build_hash_based_filter('pk', lookback_days=lookback_days) }}
```

### Issue: New chain not getting full load

**Common Causes:**

1. **Chain not in `evm_chains_config`:**
```python
# Add to macros/config/evm_chains_config.sql
{'name': 'new_chain', 'model_ref': 'gold_new_chain', 'available_facts': ['blocks', 'events', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']}
```

2. **Using wrong macro:** Use `build_evm_union_all_sql` for unified tables.

---

## Performance Optimization Checklist

### All Layers
- [ ] Use incremental_predicates config (98% MERGE scan reduction)
- [ ] Cluster by `block_date` (or `artemis_chain_id, block_date`)
- [ ] Set appropriate lookback (default: 3 days)

### Bronze/Silver
- [ ] Compute hash from mutable fields only
- [ ] Use `build_hash_based_filter` for change detection
- [ ] Set `merge_exclude_columns` for metadata fields

### Unified/Core
- [ ] Use `build_evm_union_all_sql` for chain unions
- [ ] Include chain-scoped predicates
- [ ] Support `fully_backfill_chains` variable

### Testing
- [ ] Use `get_lookback_days()` in all incremental models
- [ ] Verify dev runs with `--vars '{"test_mode": true}'` (1-day window)
- [ ] Verify full-refresh loads all data: `--full-refresh`
- [ ] Verify limited full-refresh: `--full-refresh --vars '{"lookback_days": 30}'`
- [ ] Run `test_incremental_pred_cte_buffer_parity` operation

---

## Related Documentation

- [MACROS.md](./MACROS.md) - Detailed macro documentation
- [ARCHITECTURE.md](./ARCHITECTURE.md) - System architecture
- [DESIGN_DECISIONS.md](./DESIGN_DECISIONS.md) - Why these patterns
