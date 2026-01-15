# EVM Registry Architecture Code Review

## Executive Summary

This document reviews the registry-based incremental loading strategy for unified EVM fact tables. The architecture uses a persistent registry to track which chains exist in downstream tables, enabling "chain-aware" incremental logic that:

- Uses date-based lookback for existing chains
- Performs full historical loads for new chains
- Avoids circular dependencies via post-hook updates

**Overall Assessment**: The core architecture is sound. The one-run lag pattern with scaffold + post-hooks is the correct approach for this chicken-and-egg problem. However, there are several areas that need attention.

---

## Table of Contents

1. [Architecture Overview](#architecture-overview)
2. [What's Working Well](#whats-working-well)
3. [Critical Issues](#critical-issues)
4. [Performance Concerns](#performance-concerns)
5. [Missing Components](#missing-components)
6. [Recommended Fixes](#recommended-fixes)
7. [Testing Strategy](#testing-strategy)
8. [Appendix: Reference Implementation](#appendix-reference-implementation)

---

## Architecture Overview

### Current Flow

```
┌─────────────────────────────────────────────────────────────────────┐
│                           COMPILE PHASE                              │
├─────────────────────────────────────────────────────────────────────┤
│  Macros query registry (data from Run N-1)                          │
│  - build_evm_union_all_sql() checks existing_chain_ids              │
│  - build_chain_date_pred_filter() builds predicates             │
│  - Decisions made based on STALE registry data                      │
└─────────────────────────────────────────────────────────────────────┘
                                   │
                                   ▼
┌─────────────────────────────────────────────────────────────────────┐
│                          EXECUTE PHASE                               │
├─────────────────────────────────────────────────────────────────────┤
│  1. int_evm_fact_chain_registry runs FIRST (DAG dependency)         │
│     - Maintains scaffold from dbt_project.yml                       │
│     - Preserves existing data via LEFT JOIN                         │
│                                                                      │
│  2. fact_evm_events, fact_evm_blocks, etc. run SECOND               │
│     - Use compiled SQL (decisions already made)                     │
│     - New chains: WHERE 1=1 (full load)                             │
│     - Existing chains: WHERE block_date >= lookback                 │
└─────────────────────────────────────────────────────────────────────┘
                                   │
                                   ▼
┌─────────────────────────────────────────────────────────────────────┐
│                         POST-HOOK PHASE                              │
├─────────────────────────────────────────────────────────────────────┤
│  update_registry_for_fact_table() fires after each fact table       │
│  - MERGE updates registry with fresh stats                          │
│  - Outside DAG (no circular dependency)                             │
│  - Data available for Run N+1                                       │
└─────────────────────────────────────────────────────────────────────┘
```

### Key Design Decisions

| Decision | Rationale |
|----------|-----------|
| One-run lag | Unavoidable with dbt's compile-then-execute model |
| Scaffold from config | Ensures registry always has valid structure |
| Post-hook updates | Avoids circular ref() dependencies |
| record_count > 0 check | Distinguishes "chain exists but empty" from "chain never loaded" |

---

## What's Working Well

### 1. Circular Dependency Avoidance

The registry model never uses `ref()` to query fact tables. All data flows via post-hooks, which execute outside the DAG.

```sql
-- CORRECT: Registry only reads from itself and config
select * from {{ this }}  -- self-reference for incremental

-- NEVER: Registry querying fact tables
select * from {{ ref('fact_evm_events') }}  -- would create circular dep
```

### 2. Cold Start Handling

The scaffold approach ensures the registry always has a valid structure:

```sql
-- Scaffold generates all valid (fact_type, chain_id) combinations
-- Even on first run, this produces a complete structure
with scaffold as (
    {{ generate_chain_registry_scaffold() }}
)
-- LEFT JOIN ensures new chains appear with NULL/0 values
select
    s.fact_type,
    s.artemis_chain_id,
    coalesce(e.record_count, 0) as record_count  -- 0 = new chain
from scaffold s
left join existing_data e ...
```

### 3. New Chain Detection Logic

The macro correctly identifies new chains:

```sql
{% set is_new_chain = chain_artemis_id not in existing_chain_ids %}

{% if is_new_chain or not registry_available %}
where 1=1  -- Full load for new chains
{% else %}
where block_date >= dateadd(day, -{{ lookback_days + 1 }}, sysdate())
{% endif %}
```

### 4. Forced Chain Reprocessing

The `force_full_chains` parameter provides an escape hatch for manual reprocessing:

```bash
dbt run --select fact_evm_events --vars '{"force_full_chains": ["ethereum"]}'
```

---

## Critical Issues

### Issue 1: Registry Table Location Mismatch (Severity: Medium)

**Problem**: The macro hardcodes the registry location, which could drift from the actual model config.

**Current Code**:
```python
# In build_evm_union_all_sql and build_chain_date_pred_filter
{% set registry_relation = adapter.get_relation(
    database='CORE',
    schema='EVM',
    identifier='fact_evm_chain_registry'
) %}
```

**Model Config**:
```python
{{ config(
    database="CORE",
    schema="EVM",
    alias="fact_evm_chain_registry",  # This is the identifier
) }}
```

**Risk**: If someone changes the alias or moves the table, macros silently fall back to "registry not available" mode, causing unexpected full loads.

**Recommendation**: Create a helper macro for the registry location:

```sql
{% macro get_registry_relation() %}
    {%- set registry = adapter.get_relation(
        database=var('registry_database', 'CORE'),
        schema=var('registry_schema', 'EVM'),
        identifier=var('registry_table', 'fact_evm_chain_registry')
    ) -%}
    {{ return(registry) }}
{% endmacro %}
```

Then use it everywhere:
```sql
{% set registry_relation = get_registry_relation() %}
```

---

### Issue 2: Post-Hook Race Condition (Severity: High)

**Problem**: If multiple fact tables run in parallel, their post-hooks fire simultaneously and could conflict on the registry MERGE.

**Scenario**:
```
Time 0: fact_evm_events completes, post-hook starts MERGE
Time 0: fact_evm_blocks completes, post-hook starts MERGE
Time 1: Both MERGEs try to UPDATE the same registry rows
Time 2: One fails or overwrites the other's changes
```

**Symptoms**:
- Registry shows incorrect `last_processed_at` timestamps
- `record_count` reflects only one table's data
- Intermittent "full load" behavior for chains that should be incremental

**Recommendation**: Add explicit locking or serialize the post-hooks:

**Option A: Use separate registry rows per fact_type (current design)**

This should work if Snowflake's MERGE handles concurrent updates to different rows. Verify with testing.

**Option B: Add explicit transaction control**

```sql
{% macro update_registry_for_fact_table(fact_type) %}
    BEGIN TRANSACTION;
    -- Your existing MERGE logic
    MERGE INTO CORE.EVM.fact_evm_chain_registry AS target
    ...
    COMMIT;
{% endmacro %}
```

**Option C: Serialize fact table execution**

In your dbt execution, run fact tables sequentially:
```bash
dbt run --select fact_evm_events
dbt run --select fact_evm_blocks
dbt run --select fact_evm_transactions
```

---

### Issue 3: Incremental Predicate May Not Prune Effectively (Severity: Medium)

**Problem**: The predicate uses OR logic that may prevent partition pruning:

```sql
-- Current predicate
dbt_internal_dest.block_date >= dateadd(day, -4, sysdate())
OR dbt_internal_dest.artemis_chain_id IN ('chain_id_1', 'chain_id_2')
```

**Risk**: Snowflake might scan all partitions when OR conditions are present, negating the performance benefit.

**Recommendation**: Test the query plan with `EXPLAIN` and consider restructuring if needed:

```sql
-- Alternative: Use UNION approach in the source CTE
-- This keeps the predicate simple
dbt_internal_dest.block_date >= dateadd(day, -4, sysdate())
```

And handle forced chains entirely in the source query (which you already do).

---

## Performance Concerns

### Concern 1: Post-Hook Full Table Scan for New Chains

**Current Logic**:
```sql
WHERE
    artemis_chain_id NOT IN (SELECT artemis_chain_id FROM existing_chains)
    OR
    (artemis_chain_id IN (SELECT artemis_chain_id FROM existing_chains)
     AND block_date >= DATEADD(day, -4, CURRENT_TIMESTAMP()))
```

**Problem**: The OR condition may cause Snowflake to scan all partitions.

**Recommended Fix**:
```sql
-- Replace OR with UNION ALL for better pruning
WITH existing_chains AS (
    SELECT DISTINCT artemis_chain_id
    FROM CORE.EVM.fact_evm_chain_registry
    WHERE fact_type = '{{ fact_type }}'
      AND last_processed_at IS NOT NULL
),
new_chain_stats AS (
    -- New chains: full scan (one-time cost)
    SELECT
        '{{ fact_type }}' as fact_type,
        artemis_chain_id,
        MIN(block_date) as first_seen_at,
        MAX(block_date) as last_seen_at,
        COUNT(*) as record_count,
        MAX(ingested_at) as last_processed_at
    FROM {{ this }}
    WHERE artemis_chain_id NOT IN (SELECT artemis_chain_id FROM existing_chains)
    GROUP BY 1, 2
),
existing_chain_stats AS (
    -- Existing chains: recent window only (fast)
    SELECT
        '{{ fact_type }}' as fact_type,
        artemis_chain_id,
        MIN(block_date) as first_seen_at,
        MAX(block_date) as last_seen_at,
        COUNT(*) as record_count,
        MAX(ingested_at) as last_processed_at
    FROM {{ this }}
    WHERE artemis_chain_id IN (SELECT artemis_chain_id FROM existing_chains)
      AND block_date >= DATEADD(day, -{{ var('lookback_days', 3) + 1 }}, CURRENT_TIMESTAMP())
    GROUP BY 1, 2
),
combined_stats AS (
    SELECT * FROM new_chain_stats
    UNION ALL
    SELECT * FROM existing_chain_stats
)
-- Then use combined_stats in the MERGE
```

### Concern 2: Registry Query at Compile Time

**Current Behavior**: Every macro call queries the registry during compilation:

```sql
{% set existing_chains_query %}
    select distinct artemis_chain_id from {{ registry_relation }} ...
{% endset %}
{% set existing_chain_results = run_query(existing_chains_query) %}
```

**Impact**: For large projects with many models, this adds latency to `dbt compile`.

**Recommendation**: Cache the registry query result:

```sql
{% macro get_existing_chains_cached(fact_type) %}
    {# Use dbt's native caching for run_query results #}
    {% set cache_key = 'existing_chains_' ~ fact_type %}
    
    {% if cache_key not in _existing_chains_cache %}
        {% set query %}
            select distinct artemis_chain_id
            from {{ get_registry_relation() }}
            where fact_type = '{{ fact_type }}'
              and record_count > 0
        {% endset %}
        {% do _existing_chains_cache.update({cache_key: run_query(query)}) %}
    {% endif %}
    
    {{ return(_existing_chains_cache[cache_key]) }}
{% endmacro %}

{# Initialize cache at module level #}
{% set _existing_chains_cache = {} %}
```

---

## Missing Components

### Missing 1: `generate_chain_registry_scaffold` Macro

This macro is referenced but not provided. Here's what it should look like:

```sql
{% macro generate_chain_registry_scaffold() %}
    {#-
        Generates scaffold of all (fact_type, chain_id) combinations
        from dbt_project.yml vars.evm_chains configuration.
        
        Returns SQL that produces a table with columns:
        - fact_type: varchar
        - artemis_chain_id: varchar
    -#}
    {% set evm_chains = var('evm_chains', []) %}
    {% set chain_map = get_artemis_chain_id_map() %}
    {% set fact_types = ['blocks', 'events', 'traces', 'transactions'] %}
    
    SELECT fact_type, artemis_chain_id
    FROM (VALUES
        {% for chain in evm_chains %}
            {% set chain_id = chain_map.get(chain.name | lower) %}
            {% set supported = chain.get('fact_types', fact_types) %}
            {% for ft in supported %}
                ('{{ ft }}', '{{ chain_id }}'){% if not loop.last or not loop.parent.last %},{% endif %}
            {% endfor %}
        {% endfor %}
    ) AS scaffold(fact_type, artemis_chain_id)
{% endmacro %}
```

### Missing 2: `get_forced_chain_ids_sql` Macro

Referenced in `build_chain_date_cte_filter` but not provided:

```sql
{% macro get_forced_chain_ids_sql(force_full_chains) %}
    {#-
        Returns SQL subquery for forced chain IDs.
        Uses dim_chains lookup for flexibility.
    -#}
    SELECT DISTINCT artemis_chain_id 
    FROM GOLD.CHAIN_METADATA.CHAINS 
    WHERE lower(chain) IN (
        {% for chain in force_full_chains %}
            '{{ chain | lower }}'{% if not loop.last %},{% endif %}
        {% endfor %}
    )
{% endmacro %}
```

---

## Recommended Fixes

### Fix 1: Centralize Registry Configuration

Create a single source of truth for registry settings:

```sql
-- macros/registry/registry_config.sql

{% macro registry_config() %}
    {{ return({
        'database': 'CORE',
        'schema': 'EVM',
        'table': 'fact_evm_chain_registry',
        'fact_types': ['blocks', 'events', 'traces', 'transactions']
    }) }}
{% endmacro %}

{% macro get_registry_relation() %}
    {% set config = registry_config() %}
    {{ return(adapter.get_relation(
        database=config.database,
        schema=config.schema,
        identifier=config.table
    )) }}
{% endmacro %}
```

### Fix 2: Add Registry Validation Test

Create a test to catch registry issues early:

```sql
-- tests/registry_health_check.sql

-- Verify registry has entries for all configured chains
WITH expected AS (
    {{ generate_chain_registry_scaffold() }}
),
actual AS (
    SELECT fact_type, artemis_chain_id
    FROM {{ ref('int_evm_fact_chain_registry') }}
)
SELECT 
    e.fact_type,
    e.artemis_chain_id,
    'Missing from registry' as issue
FROM expected e
LEFT JOIN actual a 
    ON e.fact_type = a.fact_type 
    AND e.artemis_chain_id = a.artemis_chain_id
WHERE a.artemis_chain_id IS NULL
```

### Fix 3: Add Observability Logging

Enhance macros with logging for debugging:

```sql
{% macro build_evm_union_all_sql(fact_type, lookback_days=none, force_full_chains=[]) %}
    {# ... existing setup ... #}
    
    {# Add logging for observability #}
    {% if execute %}
        {{ log("=== build_evm_union_all_sql ===", info=true) }}
        {{ log("  fact_type: " ~ fact_type, info=true) }}
        {{ log("  registry_available: " ~ registry_available, info=true) }}
        {{ log("  existing_chain_ids: " ~ existing_chain_ids | join(', '), info=true) }}
        {{ log("  forced_chain_ids: " ~ forced_chain_ids | join(', '), info=true) }}
    {% endif %}
    
    {# ... rest of macro ... #}
{% endmacro %}
```

### Fix 4: Handle Chain Removal Gracefully

Add logic to handle chains removed from config:

```sql
-- In int_evm_fact_chain_registry model

-- Add flag for chains no longer in config
select
    s.fact_type,
    s.artemis_chain_id,
    e.first_seen_at,
    e.last_seen_at,
    coalesce(e.record_count, 0) as record_count,
    e.last_processed_at,
    CASE 
        WHEN s.artemis_chain_id IS NULL THEN true 
        ELSE false 
    END as is_deprecated  -- Chain removed from config
from scaffold s
full outer join existing_data e  -- Changed from LEFT JOIN
    on s.fact_type = e.fact_type
    and s.artemis_chain_id = e.artemis_chain_id
```

---

## Testing Strategy

### Test 1: Cold Start Simulation

```bash
# 1. Drop registry table
dbt run-operation drop_relation --args '{relation: ref("int_evm_fact_chain_registry")}'

# 2. Run registry first
dbt run --select int_evm_fact_chain_registry --full-refresh --vars '{"allow_full_refresh_registries": true}'

# 3. Verify scaffold created
dbt run-operation test_registry_scaffold

# 4. Run fact tables
dbt run --select fact_evm_events

# 5. Verify registry updated
dbt run-operation verify_registry_updated
```

### Test 2: New Chain Addition

```bash
# 1. Add new chain to dbt_project.yml
# vars:
#   evm_chains:
#     - name: ethereum
#       ...
#     - name: new_chain  # <-- Add this
#       ...

# 2. Run registry (creates scaffold entry)
dbt run --select int_evm_fact_chain_registry

# 3. Verify new chain has record_count = 0
SELECT * FROM CORE.EVM.fact_evm_chain_registry 
WHERE artemis_chain_id = 'new_chain_id';

# 4. Run fact table (should do full load for new chain)
dbt run --select fact_evm_events

# 5. Verify registry updated with new chain data
SELECT * FROM CORE.EVM.fact_evm_chain_registry 
WHERE artemis_chain_id = 'new_chain_id';
-- Should now have record_count > 0
```

### Test 3: Forced Chain Reprocessing

```bash
# 1. Note current registry state
SELECT * FROM CORE.EVM.fact_evm_chain_registry 
WHERE artemis_chain_id = 'ethereum_chain_id';

# 2. Run with force flag
dbt run --select fact_evm_events --vars '{"force_full_chains": ["ethereum"]}'

# 3. Check logs for "FORCED" annotation
# 4. Verify full data was loaded (not just lookback window)
```

### Test 4: Post-Hook Verification

```sql
-- Run this after fact table execution to verify post-hook fired
SELECT 
    fact_type,
    artemis_chain_id,
    record_count,
    last_processed_at,
    DATEDIFF(minute, last_processed_at, CURRENT_TIMESTAMP()) as minutes_since_update
FROM CORE.EVM.fact_evm_chain_registry
WHERE fact_type = 'events'
ORDER BY last_processed_at DESC;

-- All rows should have last_processed_at within last few minutes
```

---

## Appendix: Reference Implementation

### Complete Registry Macro Set

For a complete, tested implementation, the following macros should exist:

| Macro | Purpose | File |
|-------|---------|------|
| `registry_config` | Centralized config | `macros/registry/config.sql` |
| `get_registry_relation` | Safe registry lookup | `macros/registry/config.sql` |
| `get_existing_chains` | Query existing chains | `macros/registry/queries.sql` |
| `generate_chain_registry_scaffold` | Create scaffold SQL | `macros/registry/scaffold.sql` |
| `build_evm_union_all_sql` | Generate UNION ALL | `macros/evm/union.sql` |
| `build_chain_date_pred_filter` | Incremental predicate | `macros/evm/predicates.sql` |
| `build_chain_date_cte_filter` | CTE WHERE clause | `macros/evm/predicates.sql` |
| `update_registry_for_fact_table` | Post-hook updater | `macros/registry/post_hooks.sql` |
| `get_artemis_chain_id_map` | Static chain ID lookup | `macros/helpers/chain_ids.sql` |
| `get_forced_chain_ids_sql` | Forced chains SQL | `macros/helpers/chain_ids.sql` |

### Recommended File Structure

```
macros/
├── registry/
│   ├── config.sql              # registry_config, get_registry_relation
│   ├── scaffold.sql            # generate_chain_registry_scaffold
│   ├── queries.sql             # get_existing_chains, get_existing_chains_cached
│   └── post_hooks.sql          # update_registry_for_fact_table
├── evm/
│   ├── union.sql               # build_evm_union_all_sql
│   └── predicates.sql          # build_chain_date_*_filter
└── helpers/
    └── chain_ids.sql           # get_artemis_chain_id_map, get_forced_chain_ids_sql

models/
├── core/
│   └── evm/
│       └── int_evm_fact_chain_registry.sql
└── gold/
    └── evm/
        ├── fact_evm_events.sql
        ├── fact_evm_blocks.sql
        ├── fact_evm_transactions.sql
        └── fact_evm_traces.sql

tests/
├── registry_health_check.sql
└── registry_completeness.sql
```

---

## Summary of Action Items

| Priority | Item | Effort |
|----------|------|--------|
| **High** | Test post-hook race condition with parallel execution | 2h |
| **High** | Add missing `generate_chain_registry_scaffold` macro | 1h |
| **High** | Add missing `get_forced_chain_ids_sql` macro | 30m |
| **Medium** | Centralize registry config to prevent drift | 1h |
| **Medium** | Optimize post-hook query with UNION instead of OR | 1h |
| **Medium** | Add registry health check test | 1h |
| **Low** | Add observability logging to macros | 2h |
| **Low** | Handle deprecated chains gracefully | 1h |

---

*Document generated: 2026-01-14*
*Review scope: EVM registry architecture for unified fact tables*
