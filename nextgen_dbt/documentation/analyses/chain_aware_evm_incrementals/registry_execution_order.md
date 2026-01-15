# Registry Execution Order Analysis

**Date**: 2026-01-14
**Issue**: Registry needs to execute both BEFORE (compile) and AFTER (update) fact tables

## The Problem

The registry has two roles that create a circular dependency:

1. **Compile-time role** (BEFORE fact tables):
   - Fact tables query registry during compilation
   - Registry tells them which chains are "new" vs "existing"
   - Determines `where 1=1` (full) vs `where block_date >= ...` (incremental)

2. **Runtime role** (AFTER fact tables):
   - Registry must update AFTER fact tables run
   - Tracks new data via `ingested_at > max(last_processed_at)`
   - Keeps state fresh for next run

## Why This Matters

**Scenario that could fail:**
1. Run 1: Add "base" chain to config
2. Registry says "base is new" → `where 1=1` generated
3. fact_evm_blocks runs, loads all base data
4. Registry updates: base now has `record_count > 0`
5. **Someone truncates fact_evm_blocks for base chain**
6. Run 2: Registry still thinks base has data → generates incremental predicate
7. Base historical data is MISSED!

## Current Safety Mechanisms

### 1. dbt's `is_incremental()` Protection

```sql
{% if not is_incremental() %}
where 1=1
{% else %}
    {% if is_new_chain %}
    where 1=1
    {% else %}
    where block_date >= ...
    {% endif %}
{% endif %}
```

**If target table doesn't exist:**
- `is_incremental()` returns FALSE
- All chains get `where 1=1`
- Registry state is **overridden**

**Protection:** If `GOLD.EVM.fact_evm_blocks` is completely deleted, all chains get full load.

### 2. Registry Incremental Logic

```sql
where ingested_at > (
    select coalesce(max(last_processed_at), '1900-01-01')
    from {{ this }}
    where fact_type = 'blocks'
)
```

- Only processes NEW data since last registry run
- Doesn't overwrite existing chain records unless they have new data

**Protection:** If fact table is truncated but not deleted, registry won't automatically detect it.

## The Gap

**Partial truncation scenario:**
- Table exists (`is_incremental()` = TRUE) ✅
- But specific chain data deleted (e.g., DELETE WHERE artemis_chain_id = 'base')
- Registry still shows `record_count > 0` for base
- Next run: Base uses incremental predicate ❌
- **Historical data is missed**

## Solutions

### Option 1: Always Run Registry First (Current Approach)

**Execution order:**
```bash
# Always run in this sequence:
dbt run --select int_evm_fact_chain_registry  # Update registry FIRST
dbt run --select fact_evm_blocks fact_evm_events fact_evm_traces fact_evm_transactions
dbt run --select int_evm_fact_chain_registry  # Update registry AFTER
```

**Pros:**
- Simple orchestration
- Explicit control
- Works with current design

**Cons:**
- Requires manual ordering
- Easy to forget
- Not enforceable in dbt DAG

### Option 2: Add Table Existence Check to Registry

Modify registry to verify fact tables actually have data:

```sql
blocks_chains as (
    {% if is_incremental() %}
        {% set fact_table_exists = load_relation(ref('fact_evm_blocks')) is not none %}
        {% if fact_table_exists %}
            -- Check if chain actually has data in fact table
            select
                'blocks' as fact_type,
                artemis_chain_id,
                case
                    when count(*) > 0 then min(block_date)
                    else null
                end as first_seen_at,
                max(block_date) as last_seen_at,
                count(*) as record_count,  -- Could be 0 if data deleted
                max(ingested_at) as last_processed_at
            from {{ ref('fact_evm_blocks') }}
            where ingested_at > (...)
            OR artemis_chain_id in (
                -- Re-validate chains that had data before
                select artemis_chain_id
                from {{ this }}
                where fact_type = 'blocks'
                and record_count > 0
            )
            group by 1, 2
        ...
```

**Pros:**
- Self-healing (detects deleted chain data)
- More robust

**Cons:**
- More expensive queries
- Scans entire fact table periodically
- Complexity

### Option 3: Add Data Quality Tests

Create tests that alert on registry/fact table mismatches:

```sql
-- tests/registry_fact_table_consistency.sql
with registry_chains as (
    select artemis_chain_id, fact_type
    from {{ ref('int_evm_fact_chain_registry') }}
    where record_count > 0
),

fact_chains as (
    select distinct artemis_chain_id, 'blocks' as fact_type
    from {{ ref('fact_evm_blocks') }}
)

-- Chains in registry but not in fact table
select *
from registry_chains
left join fact_chains using (artemis_chain_id, fact_type)
where fact_chains.artemis_chain_id is null
```

**Pros:**
- Detects inconsistencies
- Simple to implement
- Doesn't change core logic

**Cons:**
- Only alerts, doesn't fix
- Reactive, not proactive

### Option 4: Trust is_incremental() + Operational Process

**Accept current behavior:**
- If table deleted: `is_incremental()` = FALSE → full load
- If data truncated but table exists: **Operational issue**
- Document requirement: "Don't truncate fact tables, rebuild with full-refresh instead"

**Pros:**
- Simplest
- Matches dbt patterns
- Actual deletion scenario is rare

**Cons:**
- Doesn't protect against partial truncation
- Requires team discipline

## Recommendation

**Hybrid Approach:**

1. **Document execution order** (this doc + SEED_FREE_REGISTRY_QUICKSTART.md)
   - Always run registry before AND after fact tables
   - Use dbt selectors to enforce: `dbt run --select +fact_evm_blocks+`

2. **Add data quality test** (Option 3)
   - Alerts on registry/fact table mismatches
   - Catches operational errors

3. **Operational policy**
   - Never manually truncate fact tables
   - Use `dbt run --full-refresh` for rebuilds
   - When `is_incremental()` = FALSE, all chains get full load (safe)

## For Your Specific Use Case

Based on your comment:
> "We need the registry to be executed BEFORE in the chain for the creation of EVM.fact_* tables. And then immediately after to update as well."

**Current state is actually safe** because:

1. **BEFORE (compile time):**
   - Registry state at compile time determines predicates
   - Even if stale, `is_incremental()` protects against deleted tables

2. **AFTER (runtime):**
   - Registry updates after fact tables run
   - Next run gets fresh state

3. **Stale state scenario:**
   - If table deleted: `is_incremental()` overrides registry
   - If table exists but data missing: **This is the gap**

**For your workflow:**
```bash
# Recommended run sequence:
dbt run --select int_evm_fact_chain_registry  # Refresh registry first
dbt run --select fact_evm_blocks+             # Run blocks and downstream
dbt run --select int_evm_fact_chain_registry  # Update registry after
```

Or use dbt selectors:
```yaml
# selectors.yml
selectors:
  - name: evm_facts_with_registry
    definition:
      union:
        - method: fqn
          value: int_evm_fact_chain_registry
        - method: fqn
          value: fact_evm_blocks
        - method: fqn
          value: fact_evm_events
        - method: fqn
          value: fact_evm_traces
        - method: fqn
          value: fact_evm_transactions
```

Then: `dbt run --selector evm_facts_with_registry`

## Conclusion

The architecture is **safe for the common case** (table deletion), but has a **gap for partial data deletion**. This is acceptable if:
1. Team follows operational policy (no manual truncation)
2. Data quality tests alert on inconsistencies
3. Execution order is documented and followed

The predicate for new chains is indeed "less critical" as you noted, since the target is empty.
