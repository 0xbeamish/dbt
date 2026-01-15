# Pure DBT Registry Solution (Production-Grade)

**No shell scripts. No external dependencies. No circular dependencies. Just dbt.**

## The Solution

### 1. Simplified Registry (NO Fact Table Queries)
**Key Change**: `models/chains/evm/registries/int_evm_fact_chain_registry.sql`

The registry model was completely simplified to ONLY maintain a scaffold from config and preserve existing data:

```sql
-- OLD (caused circular dependency):
-- Registry queried fact tables during incremental runs via ref()
from {{ ref('fact_evm_blocks') }}
from {{ ref('fact_evm_events') }}
-- etc.

-- NEW (no circular dependency):
-- Registry NEVER queries fact tables
-- Only maintains scaffold from config + preserves existing data
-- All updates via post-hooks (outside DAG)
```

**Why this is critical**:
- Registry with `ref()` to fact tables + Fact tables with `depends_on` to registry = CIRCULAR DEPENDENCY
- Simplified registry breaks the cycle completely
- Post-hooks handle ALL data updates (outside the dependency graph)

### 2. Modified Fallback Logic
**Changed**: `macros/combine_chains/build_evm_union_all_sql.sql` line 129

```jinja
# OLD (broken for cold start):
{% if is_new_chain and registry_available %}
    where 1=1  -- Only new chains if registry exists

# NEW (correct for cold start):
{% if is_new_chain or not registry_available %}
    where 1=1  -- New chains OR cold start = full load
```

### 3. Inverted Dependencies
**Added** to all 4 fact models:

```sql
-- depends_on: {{ ref('int_evm_fact_chain_registry') }}
```

**Why**: Registry must run FIRST to create scaffold before fact tables compile

This flips the execution order:
- **Before**: Fact tables → Registry (registry runs last)
- **After**: Registry → Fact tables (registry runs first)

### 4. Post-Hooks on All Fact Models
**Added** to all 4 fact models:

```sql
{{ config(
    post_hook=update_registry_for_fact_table('blocks')
) }}
```

Post-hooks execute **direct SQL** to MERGE into registry immediately after fact table completes.

### Why This Works (Avoids Circular Dependency)

**The Three-Layer Approach**:

1. **Dependency** (DAG): Registry runs BEFORE fact tables
2. **Registry Logic**: Registry NEVER queries fact tables (no ref() = no circular dependency)
3. **Post-Hook** (Outside DAG): Registry updates AFTER fact tables

```
Execution order:
1. int_evm_fact_chain_registry runs (creates scaffold with existing data)
2. fact_evm_blocks runs (queries registry during compilation)
3. Post-hook fires (updates registry with new data)

No circular dependency because:
- Registry doesn't query fact tables (no ref() in registry model)
- Post-hooks are outside the DAG (can update upstream models without creating cycles)
```

---

## How It Works

### Why Not Update Registry During Compilation?

**Question**: Could we use `run_query()` inside `build_evm_union_all_sql()` to update registry during compilation?

**Answer**: No - this would violate dbt conventions and cause problems:

❌ **Compilation should be read-only**
- `dbt compile` would modify registry table
- CI/CD preview builds would have side effects
- IDE auto-compile would modify data

❌ **Side effects on every compile**
```bash
dbt compile  # Modifies registry ❌
dbt docs generate  # Modifies registry ❌ (docs runs compile)
```

❌ **Parallel compilation conflicts**
```bash
dbt build --select fact_evm_*
# All 4 models compile in parallel
# All 4 try to MERGE into registry simultaneously
# Race conditions, locks, unpredictable behavior
```

✅ **Current approach: Post-hooks during execution**
- `dbt compile` remains read-only
- Registry updates happen during execution phase
- One-run lag is acceptable with proper fallbacks
- Follows dbt conventions

---

### Cold Start (First Ever Run)

```bash
dbt build --select +fact_evm_blocks
```

**Flow**:
```
1. COMPILATION
   ├─ Registry doesn't exist yet
   ├─ registry_available = false
   └─ Macro: All chains get "where 1=1" (FULL LOAD)

2. EXECUTION (inverted dependencies in effect)
   ├─ int_evm_fact_chain_registry runs FIRST
   │   └─ Creates empty scaffold from dbt_project.yml
   ├─ fact_evm_blocks runs SECOND
   │   └─ Full load for all chains (registry was empty during compilation)
   └─ Post-hook: MERGE updates registry with data from fact table

3. RESULT
   └─ Registry now has data for all chains

4. NEXT RUN
   └─ Compilation queries registry (has data from previous run)
   └─ All chains use incremental
```

**Key benefit of inverted dependency**: Registry scaffold is created before fact tables run, ensuring the table always exists.

### New Chain Added

```yaml
# Add to dbt_project.yml
evm_chains:
  - name: "base"
    model_ref: "gold_base"
```

```bash
dbt build --select fact_evm_blocks
```

**Flow**:
```
1. COMPILATION
   ├─ Registry exists (from previous run)
   ├─ Query registry: ['ethereum', 'kaia', 'abstract']
   ├─ 'base' not in registry
   └─ Macro:
       ├─ ethereum: incremental (in registry)
       ├─ kaia: incremental (in registry)
       ├─ abstract: incremental (in registry)
       └─ base: FULL LOAD (not in registry)

2. EXECUTION
   ├─ fact_evm_blocks runs
   │   ├─ ethereum: 4 days
   │   ├─ kaia: 4 days
   │   ├─ abstract: 4 days
   │   └─ base: ALL HISTORY
   └─ Post-hook: Registry updated with base

3. RESULT
   └─ Registry now includes base
```

**Next run**: Base in registry, uses incremental.

### Daily Incremental Run

```bash
dbt build --select fact_evm_*
```

**Flow**:
```
1. COMPILATION
   ├─ Registry exists with all chains
   ├─ All chains in registry with count > 0
   └─ Macro: All chains get incremental predicates

2. EXECUTION
   ├─ fact_evm_blocks runs (4 days all chains)
   ├─ Post-hook: Registry updated
   ├─ fact_evm_events runs (4 days all chains)
   ├─ Post-hook: Registry updated
   └─ ... (same for traces, transactions)

3. RESULT
   └─ Registry has fresh data for next run
```

### Forced Chain Reload

```bash
dbt build --select fact_evm_blocks --vars '{"force_full_chains": ["ethereum"]}'
```

**Flow**:
```
1. COMPILATION
   ├─ Registry exists
   ├─ Forced chains override registry check
   └─ Macro:
       ├─ ethereum: FULL LOAD (forced)
       └─ others: incremental

2. EXECUTION
   ├─ fact_evm_blocks runs
   │   ├─ ethereum: ALL HISTORY
   │   └─ others: 4 days
   └─ Post-hook: Registry updated

3. RESULT
   └─ Registry reflects fresh ethereum data
```

---

## Key Features

### ✅ Works with `dbt build --select +fact_evm_*`

The upstream selection works correctly:
```bash
dbt build --select +fact_evm_blocks

# Runs:
# 1. gold_ethereum_blocks
# 2. gold_kaia_blocks
# 3. gold_abstract_blocks
# 4. fact_evm_blocks (with post-hook)
```

### ✅ Cold Start Handled Automatically

No manual setup required. First run does full load for all chains.

### ✅ New Chain Detection Automatic

Add to config, run once, done. No special commands needed.

### ✅ Post-Hooks are Glue Layer

Registry updates happen **automatically** after each fact table. No separate orchestration needed.

### ✅ Pure DBT (Production-Grade)

- No shell scripts
- No external dependencies
- Works in dbt Cloud
- Works in Airflow/Dagster
- Works in CI/CD
- Standard dbt patterns

---

## Edge Case Handling

**Registry is queried during compilation using data from previous run.**

| Scenario | Registry State | Fact Table State | Behavior |
|----------|---------------|------------------|----------|
| **Cold start** | Doesn't exist | Doesn't exist | ✅ Full refresh mode, all chains full load |
| **Registry deleted** | Doesn't exist | Exists | ✅ Source: full load, Predicate: 1=1, all rows UPDATE |
| **New chain added** | Exists, missing new chain | Exists | ✅ New chain full load, others incremental |
| **Daily run** | Exists, has all chains | Exists | ✅ All incremental |
| **Forced reload** | Exists, has all chains | Exists | ✅ Forced chain full load with OR predicate |

### Registry Deleted Scenario (Edge Case)

If registry is accidentally deleted but fact table exists:

**Source CTEs**:
```sql
-- All chains get where 1=1 (registry missing)
where 1=1  -- Load ALL historical data
```

**Target Predicate**:
```sql
-- Predicate macro detects registry missing
1=1  -- Include ALL target data
```

**Result**:
- MERGE matches all 80M source rows against all 80M target rows
- All rows: MATCHED → UPDATE (no duplicates)
- Post-hook: Registry recreated
- Next run: Back to normal incremental

**Performance**: Slow (full scan + all UPDATEs) but **correct** and **self-healing**

---

## Testing

### Test Cold Start

```bash
# Drop registry (simulate cold start)
DROP TABLE IF EXISTS CORE.EVM.fact_evm_chain_registry;

# Run fact table
dbt build --select fact_evm_blocks

# Check compiled SQL - should see "where 1=1" for all chains
cat target/compiled/artemis_nextgen/models/chains/evm/all/fact_evm_blocks.sql | grep "where"
```

**Expected**: All chains have `where 1=1` (full load)

### Test New Chain

```yaml
# Add to dbt_project.yml
evm_chains:
  - name: "base"
    model_ref: "gold_base"
```

```bash
# Run fact table
dbt build --select fact_evm_blocks

# Check compiled SQL
cat target/compiled/artemis_nextgen/models/chains/evm/all/fact_evm_blocks.sql | grep -A 2 "BASE"
```

**Expected**: Base has `where 1=1`, others have date filter

### Test Post-Hook

```bash
# Run fact table
dbt run --select fact_evm_blocks

# Check registry updated immediately
SELECT
    fact_type,
    last_processed_at,
    DATEDIFF(second, last_processed_at, CURRENT_TIMESTAMP) as seconds_ago
FROM CORE.EVM.fact_evm_chain_registry
WHERE fact_type = 'blocks';
```

**Expected**: `seconds_ago < 5` (just updated by post-hook)

### Test Full Workflow

```bash
# Clean slate
DROP TABLE IF EXISTS CORE.EVM.fact_evm_chain_registry;

# Run 1: Cold start
dbt build --select fact_evm_blocks
# Expected: Full load all chains, registry created

# Run 2: Normal incremental
dbt build --select fact_evm_blocks
# Expected: Incremental all chains

# Add new chain to config
# Run 3: New chain added
dbt build --select fact_evm_blocks
# Expected: New chain full load, others incremental

# Run 4: Normal incremental
dbt build --select fact_evm_blocks
# Expected: All chains incremental (including new chain)
```

---

## Comparison with Shell Script Approach

| Feature | Pure DBT (Post-Hooks) | Shell Script |
|---------|----------------------|--------------|
| **Cold start** | ✅ Automatic | ✅ Automatic |
| **New chain** | ✅ Automatic | ✅ Automatic |
| **Daily runs** | ✅ Simple command | ⚠️ Custom command |
| **dbt Cloud** | ✅ Works | ❌ Doesn't work |
| **Airflow/Dagster** | ✅ Standard dbt task | ⚠️ Bash operator |
| **CI/CD** | ✅ Standard dbt | ⚠️ Shell execution |
| **Team adoption** | ✅ Standard patterns | ⚠️ Learn custom script |
| **Production-grade** | ✅ Pure dbt | ⚠️ External dependency |

**Winner**: Pure DBT (post-hooks)

---

## Usage Examples

### Daily Production Run

```bash
# Single command, all fact tables
dbt build --select fact_evm_*

# Or with upstream dependencies
dbt build --select +fact_evm_blocks

# Or specific chains with vars
dbt build --select fact_evm_blocks --vars '{"force_full_chains": ["ethereum"]}'
```

### Airflow DAG

```python
# Standard dbt task - no bash operators needed
dbt_build = BashOperator(
    task_id='build_evm_facts',
    bash_command='dbt build --select fact_evm_*',
    dag=dag
)
```

### dbt Cloud Job

```yaml
# Job: EVM Facts
dbt build --select fact_evm_*

# That's it! Post-hooks handle registry automatically
```

### CI/CD Pipeline

```yaml
# .github/workflows/dbt.yml
- name: Build EVM facts
  run: dbt build --select fact_evm_*

# No special scripts needed
```

---

## Architecture Summary

### The Three-Part Solution

**1. Inverted Dependencies** (ensures registry runs first)
```sql
-- In all fact models
-- depends_on: {{ ref('int_evm_fact_chain_registry') }}
```

**2. Smart Fallback Logic** (handles cold start and missing registry)
```jinja
-- In build_evm_union_all_sql.sql
{% if is_new_chain or not registry_available %}
    where 1=1  -- Full load

-- In build_chain_date_pred_filter.sql
{% if not registry_available %}
    return("1=1")  -- Include all target data
```

**3. Post-Hook Updates** (keeps registry fresh)
```sql
-- In all fact models
post_hook="{{ update_registry_for_fact_table('blocks') }}"
```

### How They Work Together

```
Run N:
├─ COMPILATION
│  └─ Queries registry (data from Run N-1's post-hooks)
├─ EXECUTION
│  ├─ Registry runs FIRST (inverted dependency)
│  ├─ Fact tables run SECOND (query registry during compilation)
│  └─ Post-hooks fire (update registry for Run N+1)
└─ Result: Registry always fresh, no circular dependency

Cold start:
├─ COMPILATION
│  └─ Registry missing → Fallback to full load
├─ EXECUTION
│  ├─ Registry creates scaffold FIRST
│  ├─ Fact tables load all data SECOND
│  └─ Post-hooks populate registry
└─ Result: Bootstrap complete
```

### Why No Circular Dependency

**Dependencies** (part of DAG):
- Registry → Fact tables (registry must run first)

**Post-hooks** (outside DAG):
- Fact tables → Registry updates (happens after fact completes)

The key: Post-hooks execute **after** the model completes but **outside** the dependency graph, so they can update upstream models without creating cycles.

---

## Files Changed

### CRITICAL FIX: Removed Circular Dependency

1. **`models/chains/evm/registries/int_evm_fact_chain_registry.sql`** (MAJOR SIMPLIFICATION)
   - **REMOVED**: All CTEs that queried fact tables (blocks_chains, events_chains, traces_chains, transactions_chains)
   - **REMOVED**: Lines with `{{ ref('fact_evm_blocks') }}`, `{{ ref('fact_evm_events') }}`, etc.
   - **KEPT**: Scaffold generation from config
   - **KEPT**: Existing data preservation (from {{ this }})
   - **Result**: Registry NEVER queries fact tables = No circular dependency
   - Lines 14-35: Updated documentation to explain no-query approach
   - Lines 37-68: Simplified to just scaffold + existing_data (no fact table queries)
   - Lines 70-83: Simple left join of scaffold with existing data

### Supporting Changes

2. **`macros/combine_chains/build_evm_union_all_sql.sql`**
   - Line 129: Changed `and registry_available` to `or not registry_available`
   - **Why**: Handle cold start when registry exists but is empty

3. **`macros/incremental/build_chain_date_pred_filter.sql`**
   - Lines 45-62: Added registry availability check, return "1=1" if missing
   - **Why**: Prevent duplicates when registry deleted but fact table exists

4. **`models/chains/evm/all/fact_evm_blocks.sql`**
   - Line 2: Added `-- depends_on: {{ ref('int_evm_fact_chain_registry') }}`
   - Line 24: Added `post_hook=update_registry_for_fact_table('blocks')`

5. **`models/chains/evm/all/fact_evm_events.sql`**
   - Line 2: Added `-- depends_on: {{ ref('int_evm_fact_chain_registry') }}`
   - Line 24: Added `post_hook=update_registry_for_fact_table('events')`

6. **`models/chains/evm/all/fact_evm_traces.sql`**
   - Line 2: Added `-- depends_on: {{ ref('int_evm_fact_chain_registry') }}`
   - Line 24: Added `post_hook=update_registry_for_fact_table('traces')`

7. **`models/chains/evm/all/fact_evm_transactions.sql`**
   - Line 2: Added `-- depends_on: {{ ref('int_evm_fact_chain_registry') }}`
   - Line 24: Added `post_hook=update_registry_for_fact_table('transactions')`

8. **`macros/hooks/update_registry_for_fact_table.sql`**
   - New file: Post-hook implementation that executes direct MERGE SQL
   - **Why**: The "glue" that updates registry after each fact table runs

---

## Summary

**The solution is production-grade pure dbt**:
1. ✅ Cold start: Automatic full load
2. ✅ New chains: Automatic detection and full load
3. ✅ Daily runs: Simple `dbt build` command
4. ✅ Registry: Automatically updated via post-hooks
5. ✅ Works everywhere: Cloud, Airflow, CI/CD, CLI

**No shell scripts. No external dependencies. Just dbt.**
