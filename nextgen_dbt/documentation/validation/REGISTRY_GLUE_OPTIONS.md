# Registry Orchestration: Glue Layer Options

**Problem**: Registry must be fresh BEFORE compilation and updated AFTER execution

## The Issue with Current Approach

**Selectors alone don't solve**:
```bash
dbt build --select +fact_evm_blocks

Timeline:
1. COMPILATION → Registry queried (uses STALE data from previous run)
2. EXECUTION → Upstream dependencies run
3. EXECUTION → fact_evm_blocks runs
4. EXECUTION → Registry runs (updates with new data)

Problem: Registry compiled at step 1 with stale data!
```

**Cold start problem**:
```bash
# First ever run - registry doesn't exist
dbt build --select +fact_evm_blocks

1. COMPILATION → Registry query fails or returns empty
2. EXECUTION → All chains fallback to incremental (NOT full load!)
3. EXECUTION → Registry created

Problem: New chains missed full load opportunity!
```

---

## Option 1: Bash Wrapper Script (RECOMMENDED)

**File**: `scripts/build_evm_facts.sh`

**How it works**:
```bash
#!/bin/bash
# 1. Update registry BEFORE compilation
dbt run --select int_evm_fact_chain_registry

# 2. Build models (with fresh registry data)
dbt build --select "$SELECTION"

# 3. Update registry AFTER execution
dbt run --select int_evm_fact_chain_registry
```

**Usage**:
```bash
# Make executable
chmod +x scripts/build_evm_facts.sh

# Build all EVM facts
./scripts/build_evm_facts.sh

# Build specific fact with upstreams
./scripts/build_evm_facts.sh +fact_evm_blocks

# With vars
./scripts/build_evm_facts.sh fact_evm_blocks --vars '{"force_full_chains": ["ethereum"]}'
```

**Pros**:
- ✅ Guarantees registry fresh before compilation
- ✅ Works in cold start (creates registry first)
- ✅ Simple, explicit, predictable
- ✅ Easy to debug (can run steps manually)
- ✅ Works with dbt build --select +fact_evm_*

**Cons**:
- ❌ Requires shell script (not pure dbt)
- ❌ Team needs to remember to use script
- ❌ Doesn't work with dbt Cloud UI (custom job needed)

**When to use**:
- ✅ CLI-based workflows
- ✅ Airflow/Dagster orchestration
- ✅ CI/CD pipelines
- ✅ Local development

---

## Option 2: Post-Hook (Automatic Glue)

**File**: `macros/hooks/update_registry_for_fact_table.sql`

**How it works**:
```sql
-- In fact_evm_blocks.sql
{{ config(
    post_hook="{{ update_registry_for_fact_table('blocks') }}"
) }}
```

Post-hook runs **direct SQL** to MERGE into registry immediately after fact table completes.

**Flow**:
```
1. COMPILATION → Registry queried (uses previous run data)
2. EXECUTION → fact_evm_blocks runs
3. EXECUTION → Post-hook fires → Direct MERGE to registry
4. EXECUTION → Registry now updated

Next run:
1. COMPILATION → Registry queried (uses data from step 3 above)
```

**Update fact models**:
```sql
-- fact_evm_blocks.sql
{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["block_number", "artemis_chain_id"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_chain_date_pred_filter(lookback_days, force_full_chains)
    ],
    post_hook="{{ update_registry_for_fact_table('blocks') }}",  -- ADD THIS
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse=warehouse_size,
    database="GOLD",
    schema="EVM",
    tags=["evm_facts"]
) }}
```

**Pros**:
- ✅ Automatic (no script needed)
- ✅ Updates registry immediately after fact table
- ✅ Works with any dbt command
- ✅ Outside DAG (doesn't affect refs)
- ✅ Pure dbt (no external scripts)

**Cons**:
- ❌ First compilation still uses stale registry (one-run lag)
- ❌ Cold start: Registry doesn't exist for first compile
- ❌ Need to add post-hook to all 4 fact models
- ❌ Post-hook failures can be silent

**When to use**:
- ✅ dbt Cloud UI workflows
- ✅ When wrapper scripts not feasible
- ✅ Steady-state incremental runs
- ❌ NOT for cold start or new chain scenarios

**Cold start workaround**:
```bash
# First ever run
dbt run --select int_evm_fact_chain_registry  # Create registry
dbt build --select +fact_evm_blocks            # Now works correctly
```

---

## Option 3: Hybrid (Best of Both)

**Combine wrapper + post-hooks**

**Setup**:
1. Add post-hooks to all fact models (automatic updates)
2. Use wrapper script for important runs (cold start, new chains, forced)

**Normal daily run** (post-hooks handle it):
```bash
dbt build --select fact_evm_*
```

**Special scenarios** (wrapper ensures freshness):
```bash
# Cold start
./scripts/build_evm_facts.sh

# New chain added
./scripts/build_evm_facts.sh fact_evm_blocks

# Forced chain reload
./scripts/build_evm_facts.sh fact_evm_blocks --vars '{"force_full_chains": ["ethereum"]}'
```

**Pros**:
- ✅ Best of both worlds
- ✅ Normal runs: automatic via post-hooks
- ✅ Special runs: guaranteed fresh via wrapper
- ✅ Flexible based on scenario

**Cons**:
- ❌ Two mechanisms to maintain
- ❌ Team needs to know when to use which

---

## Comparison Matrix

| Scenario | Wrapper Script | Post-Hook Only | Hybrid |
|----------|---------------|----------------|--------|
| **Daily incremental** | ✅ Works | ✅ Works | ✅ Post-hook |
| **Cold start** | ✅ Perfect | ❌ Manual setup needed | ✅ Use wrapper |
| **New chain** | ✅ Perfect | ⚠️ One-run lag | ✅ Use wrapper |
| **Forced chain** | ✅ Perfect | ⚠️ One-run lag | ✅ Use wrapper |
| **dbt Cloud** | ❌ Custom job | ✅ Works | ⚠️ Mixed |
| **CI/CD** | ✅ Perfect | ✅ Works | ✅ Either |
| **Airflow/Dagster** | ✅ Perfect | ✅ Works | ✅ Use wrapper |
| **+fact_evm_* select** | ✅ Perfect | ⚠️ Registry lag | ✅ Use wrapper |

---

## Detailed: Post-Hook Implementation

### Step 1: Add to fact_evm_blocks.sql

```sql
{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["block_number", "artemis_chain_id"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_chain_date_pred_filter(lookback_days, force_full_chains)
    ],
    merge_exclude_columns=["block_number", "artemis_chain_id", "ingested_at"],
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse=warehouse_size,
    database="GOLD",
    schema="EVM",
    tags=["evm_facts"],
    post_hook="{{ update_registry_for_fact_table('blocks') }}"  -- ADD THIS
) }}
```

### Step 2: Repeat for other fact models

```sql
-- fact_evm_events.sql
post_hook="{{ update_registry_for_fact_table('events') }}"

-- fact_evm_traces.sql
post_hook="{{ update_registry_for_fact_table('traces') }}"

-- fact_evm_transactions.sql
post_hook="{{ update_registry_for_fact_table('transactions') }}"
```

### Step 3: Test

```bash
# Run fact table
dbt run --select fact_evm_blocks

# Check registry updated automatically
SELECT
    fact_type,
    last_processed_at,
    DATEDIFF(second, last_processed_at, CURRENT_TIMESTAMP) as seconds_ago
FROM CORE.EVM.fact_evm_chain_registry
WHERE fact_type = 'blocks';

# Should show seconds_ago < 5 (just updated by post-hook)
```

---

## Recommendation by Use Case

### Use Case 1: Pure CLI Workflow (You)
**Recommended**: **Option 1 (Wrapper Script)**

Why:
- You run `dbt build --select +fact_evm_*` from CLI
- Need registry fresh before compilation
- Cold start and new chain scenarios common
- Wrapper gives full control

### Use Case 2: dbt Cloud UI Workflow
**Recommended**: **Option 2 (Post-Hooks)** with cold start helper

Why:
- Can't run shell scripts in dbt Cloud UI
- Post-hooks work automatically
- One-time cold start setup acceptable

Setup:
```yaml
# dbt Cloud job 1: Registry Bootstrap (run once)
dbt run --select int_evm_fact_chain_registry

# dbt Cloud job 2: EVM Facts (daily)
dbt build --select fact_evm_*
```

### Use Case 3: Airflow/Dagster Orchestration
**Recommended**: **Option 1 (Wrapper Script)** OR **Option 3 (Hybrid)**

Why:
- Orchestrator can run bash scripts easily
- Need explicit control over registry timing
- Can handle all scenarios cleanly

Airflow DAG:
```python
# Task 1: Update registry
bash_operator("scripts/build_evm_facts.sh fact_evm_blocks")

# Or if using post-hooks:
# Task 1: Build facts (post-hooks handle registry)
dbt_run("build --select fact_evm_*")
```

### Use Case 4: CI/CD (Automated Testing)
**Recommended**: **Option 1 (Wrapper Script)**

Why:
- Consistent behavior across test runs
- Handles cold start automatically
- Clear pass/fail semantics

---

## Cold Start Comparison

### Wrapper Script (Automatic)
```bash
./scripts/build_evm_facts.sh

Phase 1: Registry update
  ⚠ Registry doesn't exist yet (cold start)
  ✓ Continuing with build...

Phase 2: Building models
  ✓ fact_evm_blocks built
  ✓ All chains used incremental (registry empty)

Phase 3: Registry update
  ✓ Registry created with initial data

Result: Registry created, but chains used incremental
```

**Solution for cold start**:
```bash
# Force full load for cold start
./scripts/build_evm_facts.sh fact_evm_blocks --full-refresh
```

### Post-Hook Only (Manual Setup)
```bash
# Step 1: Create registry manually
dbt run --select int_evm_fact_chain_registry

# Step 2: Now post-hooks work
dbt build --select fact_evm_blocks

Result: Must remember manual step
```

---

## Testing Each Approach

### Test Wrapper Script
```bash
# Make executable
chmod +x scripts/build_evm_facts.sh

# Test basic run
./scripts/build_evm_facts.sh fact_evm_blocks

# Expected output:
# PHASE 1: Pre-build registry update
# ✓ Registry updated before build
#
# PHASE 2: Building models
# ✓ Models built successfully
#
# PHASE 3: Post-build registry update
# ✓ Registry updated after build
#
# ✓ BUILD COMPLETED SUCCESSFULLY
```

### Test Post-Hook
```bash
# Add post-hook to fact_evm_blocks.sql (see above)

# Run model
dbt run --select fact_evm_blocks

# Check post-hook fired
SELECT
    fact_type,
    last_processed_at
FROM CORE.EVM.fact_evm_chain_registry
WHERE fact_type = 'blocks';

# Should show timestamp from just now
```

### Test Hybrid
```bash
# Daily run (post-hooks automatic)
dbt build --select fact_evm_*

# Special run (wrapper ensures freshness)
./scripts/build_evm_facts.sh +fact_evm_blocks --vars '{"force_full_chains": ["ethereum"]}'
```

---

## My Recommendation

**Start with Option 1 (Wrapper Script)** because:

1. ✅ Solves the exact problem you described
2. ✅ Works with `dbt build --select +fact_evm_*`
3. ✅ Handles cold start automatically
4. ✅ Handles new chain detection correctly
5. ✅ Simple, explicit, debuggable
6. ✅ You're already using CLI workflows

**Later add Option 2 (Post-Hooks)** for automatic daily runs:
1. Daily runs: `dbt build --select fact_evm_*` (post-hooks handle it)
2. Special runs: `./scripts/build_evm_facts.sh` (wrapper ensures freshness)

This gives you:
- Best reliability for important scenarios (wrapper)
- Convenience for routine runs (post-hooks)
- Flexibility based on context

---

**Next Steps**:
1. Review wrapper script: `scripts/build_evm_facts.sh`
2. Make executable: `chmod +x scripts/build_evm_facts.sh`
3. Test: `./scripts/build_evm_facts.sh fact_evm_blocks`
4. If works well, optionally add post-hooks for daily automation

Let me know which approach you prefer and I can help implement it!
