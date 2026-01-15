# Circular Dependency Fix - Registry Simplification

## Problem

When running `dbt run --select +fact_evm_events`, got compilation error:

```
Compilation Error in model int_evm_fact_chain_registry
dbt was unable to infer all dependencies for the model "int_evm_fact_chain_registry".
This typically happens when ref() is placed within a conditional block.

To fix this, add the following hint to the top of the model "int_evm_fact_chain_registry":
-- depends_on: {{ ref('fact_evm_blocks') }}
```

Job hung for 10+ minutes (normally ~3 minutes).

## Root Cause

**Circular dependency created by inverted dependencies + registry queries:**

```
Registry model:
├─ Had: {{ ref('fact_evm_blocks') }} inside {% if is_incremental() %}
├─ Had: {{ ref('fact_evm_events') }} inside {% if is_incremental() %}
├─ Had: {{ ref('fact_evm_traces') }} inside {% if is_incremental() %}
└─ Had: {{ ref('fact_evm_transactions') }} inside {% if is_incremental() %}

Fact models:
├─ Had: -- depends_on: {{ ref('int_evm_fact_chain_registry') }}

Result: Registry depends on fact tables AND fact tables depend on registry
= CIRCULAR DEPENDENCY
```

## Solution

**Simplify registry to NEVER query fact tables:**

### Before (Caused Circular Dependency)

```sql
-- Registry model queried all fact tables during incremental runs
blocks_chains as (
    {% if is_incremental() %}
        select
            'blocks' as fact_type,
            artemis_chain_id,
            min(block_date) as first_seen_at,
            max(block_date) as last_seen_at,
            count(*) as record_count,
            max(ingested_at) as last_processed_at
        from {{ ref('fact_evm_blocks') }}  -- ❌ Creates circular dependency
        -- ... similar for events, traces, transactions
```

### After (No Circular Dependency)

```sql
-- Registry model ONLY maintains scaffold + preserves existing data
with scaffold as (
    -- Generate from config (no DB queries)
    {{ generate_chain_registry_scaffold() }}
),

existing_data as (
    {% if is_incremental() %}
        {% set registry_exists = load_relation(this) is not none %}
        {% if registry_exists %}
            -- Preserve data from previous run (comes from post-hooks)
            select
                fact_type,
                artemis_chain_id,
                first_seen_at,
                last_seen_at,
                record_count,
                last_processed_at
            from {{ this }}  -- ✅ Query self, not fact tables
        {% else %}
            -- Edge case: Table dropped but is_incremental() true
            select ... where false  -- ✅ Treat as cold start
        {% endif %}
    {% else %}
        -- Empty on first run
        select ... where false
    {% endif %}
)

-- Left join scaffold with existing data
select
    s.fact_type,
    s.artemis_chain_id,
    e.first_seen_at,
    e.last_seen_at,
    coalesce(e.record_count, 0) as record_count,
    e.last_processed_at
from scaffold s
left join existing_data e
    on s.fact_type = e.fact_type
    and s.artemis_chain_id = e.artemis_chain_id
```

## How It Works Now

**Three-layer approach avoids circular dependency:**

1. **Dependency (DAG)**: Registry runs BEFORE fact tables
   - Fact models have `-- depends_on: {{ ref('int_evm_fact_chain_registry') }}`
   - Ensures registry creates scaffold first

2. **Registry Logic**: Registry NEVER queries fact tables
   - No `ref()` calls to fact tables
   - Only queries itself ({{ this }})
   - Breaks circular dependency

3. **Post-Hook (Outside DAG)**: Registry updates AFTER fact tables
   - Fact models have `post_hook=update_registry_for_fact_table('blocks')`
   - Post-hooks execute direct SQL MERGE (outside dependency graph)
   - Can update upstream models without creating cycles

## Execution Flow

```
Run N:
├─ COMPILATION
│  ├─ Macros query registry (has data from Run N-1's post-hooks)
│  └─ Determine which chains are new vs existing
│
├─ EXECUTION
│  ├─ 1. int_evm_fact_chain_registry runs (creates/maintains scaffold)
│  ├─ 2. fact_evm_blocks runs (queries registry for chain detection)
│  ├─ 3. Post-hook fires (MERGE updates registry with fresh data)
│  └─ ... (same for events, traces, transactions)
│
└─ RESULT
   └─ Registry has fresh data for Run N+1

No circular dependency because:
- Registry doesn't query fact tables (no ref() in registry model)
- Post-hooks are outside DAG (can update upstream without cycles)
```

## Trade-off: One-Run Lag

**Acceptable trade-off for production-grade pure dbt solution:**

| Scenario | Run 1 | Run 2 |
|----------|-------|-------|
| **Cold start** | Registry empty → Full load all chains | Registry has data → Incremental all chains |
| **New chain added** | Chain not in registry → Full load new chain | New chain in registry → Incremental |

The one-run lag is handled by:
- Cold start: Fallback logic triggers full load when registry empty
- New chain: Detected as missing from registry, triggers full load
- Daily runs: All chains incremental (using data from previous run's post-hooks)

## Testing

Test that circular dependency is resolved:

```bash
# Should compile without "unable to infer all dependencies" error
dbt compile --select +fact_evm_blocks

# Should not hang (previously hung 10+ minutes)
dbt compile --select +fact_evm_events
```

## Files Changed

**Primary fix:**
- `models/chains/evm/registries/int_evm_fact_chain_registry.sql`
  - Removed all CTEs that queried fact tables
  - Simplified to scaffold + existing_data only
  - Result: 200+ lines → 84 lines (60% reduction)

**Supporting changes:**
- All fact models already have inverted dependencies and post-hooks (no changes needed)
- Macros already have fallback logic for registry missing (no changes needed)

## Additional Safety Improvements

### 1. Explicit Existence Check for Cold Start

Added `load_relation()` check before querying registry:

```sql
{% if is_incremental() %}
    {% set registry_exists = load_relation(this) is not none %}
    {% if registry_exists %}
        -- Query registry safely
    {% else %}
        -- Treat as cold start (handles manually dropped table)
    {% endif %}
{% endif %}
```

**Why this matters:**
- Handles edge case where `is_incremental()` is true but table was manually dropped
- Explicit safety check ensures cold start always works
- More defensive programming pattern

### 2. Registry-Specific Full Refresh Protection

Changed full refresh var from generic to registry-specific:

```yaml
# OLD: Generic protection (broader scope)
full_refresh=var("allow_full_refresh_protected", false)

# NEW: Registry-specific protection (better isolation)
full_refresh=var("allow_full_refresh_registries", false)
```

**Benefits:**
- More specific control (only affects registries)
- Won't accidentally trigger with other protected models
- Better separation of concerns
- More explicit intent

**Usage:**
```bash
# Normal runs: Registry always protected
dbt build --select fact_evm_blocks

# Intentional registry full refresh:
dbt build --select int_evm_fact_chain_registry --vars '{"allow_full_refresh_registries": true}'
```

## Result

✅ No circular dependency
✅ Compilation succeeds in seconds
✅ Production-grade pure dbt solution
✅ No shell scripts, no external dependencies
✅ Works in dbt Cloud, Airflow, CI/CD
✅ Simple command: `dbt build --select +fact_evm_*`
✅ Cold start safety with explicit existence check
✅ Registry-specific full refresh protection
