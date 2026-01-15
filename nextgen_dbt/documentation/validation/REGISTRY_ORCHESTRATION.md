# EVM Fact Registry Orchestration

**Purpose**: Automatic registry updates before and after EVM fact table runs

## The Challenge

The registry (`int_evm_fact_chain_registry`) and fact tables have a symbiotic relationship:

1. **Fact tables need registry** (at compile time) for new chain detection
2. **Registry needs fact tables** (at execution time) to update record counts

This creates a circular dependency that we handle through **orchestration**.

## Solution: DBT Selectors

We use dbt selectors to automatically run the registry alongside fact tables.

### Usage

```bash
# Run all EVM fact tables + registry
dbt run --selector evm_facts_with_registry

# Run specific fact type + registry
dbt run --selector evm_blocks_with_registry
dbt run --selector evm_events_with_registry
dbt run --selector evm_traces_with_registry
dbt run --selector evm_transactions_with_registry
```

### How It Works

**Before compilation:**
- If registry exists: `build_evm_union_all_sql()` queries it for new chain detection
- If registry doesn't exist: Falls back to incremental mode for all chains (cold start)

**During execution:**
- Fact table runs first (due to dependency order)
- Registry runs second and picks up new data from fact table

**After execution:**
- Registry now has updated counts for next run
- Next compilation will use updated registry data

## Execution Flow Example

```bash
$ dbt run --selector evm_blocks_with_registry

# Step 1: Compilation (macro runs)
[INFO] build_evm_union_all_sql: Querying registry for existing chains...
[INFO] Found chains: ethereum, kaia, abstract
[INFO] All chains exist in registry, using incremental predicates

# Step 2: Execution (models run)
[RUN] fact_evm_blocks................................................. [SUCCESS]
[RUN] int_evm_fact_chain_registry.................................... [SUCCESS]

# Registry now updated with latest counts from fact_evm_blocks
```

## Cold Start (First Run)

When registry doesn't exist yet:

```bash
$ dbt run --select int_evm_fact_chain_registry
# Creates empty registry scaffold from dbt_project.yml

$ dbt run --selector evm_blocks_with_registry
# Compilation: No registry data found, uses incremental for all chains
# Execution: fact_evm_blocks runs, then registry updates with counts
```

## New Chain Detection Flow

When adding a new chain (e.g., 'base'):

```bash
# 1. Update dbt_project.yml
vars:
  evm_chains:
    - name: "base"
      model_ref: "gold_base"
      fact_types: ["blocks", "events", "transactions"]

# 2. Run with selector (automatic detection)
$ dbt run --selector evm_blocks_with_registry

# Compilation:
#   - Queries registry: ethereum, kaia, abstract found
#   - 'base' NOT in registry = NEW CHAIN
#   - Source CTE for base: where 1=1 (full load)
#   - Source CTEs for others: where block_date >= ... (incremental)

# Execution:
#   - fact_evm_blocks runs with 'base' full load
#   - Registry updates, now includes 'base' with record count > 0

# 3. Next run: 'base' is now in registry, uses incremental
```

## Selector Configuration

Defined in `/Users/chris/Projects/dbt/nextgen_dbt/selectors.yml`:

```yaml
selectors:
  - name: evm_blocks_with_registry
    description: "Run blocks fact table and update registry"
    definition:
      union:
        - models.chains.evm.all.fact_evm_blocks
        - models.chains.evm.registries.int_evm_fact_chain_registry
```

## Alternative: Manual Orchestration

If you prefer manual control:

```bash
# Pre-run: Ensure registry exists
dbt run --select int_evm_fact_chain_registry

# Main run: Fact table (queries registry at compile time)
dbt run --select fact_evm_blocks

# Post-run: Update registry with new counts
dbt run --select int_evm_fact_chain_registry
```

## Key Insights

1. **Compilation vs Execution**
   - Registry is **queried** at compile time (macro `run_query()`)
   - Registry is **updated** at execution time (model runs)
   - This is why we need orchestration (can't use pre-hooks for compile-time behavior)

2. **Graceful Degradation**
   - If registry doesn't exist: Falls back to incremental mode for all chains
   - If registry is stale: Still works, just treats more chains as "new"
   - Cold start safe: No seed files required

3. **Dependency Order**
   - DBT respects `depends_on` in registry model
   - Ensures fact tables run before registry
   - Selector just ensures both run together in one command

4. **Production Scheduling**
   - Schedule jobs to use selectors
   - Single command runs both fact table and registry
   - No need for separate orchestration logic in scheduler

## Troubleshooting

**Q: Registry showing chain as "new" when it shouldn't be?**

Check registry record counts:
```sql
SELECT * FROM CORE.EVM.fact_evm_chain_registry
WHERE fact_type = 'blocks';
```

If `record_count = 0`, chain is treated as new. Run the selector to update:
```bash
dbt run --selector evm_blocks_with_registry
```

**Q: Can I force registry rebuild?**

Yes, but be careful - registry is protected from full refresh:
```bash
# Override protection
dbt run --select int_evm_fact_chain_registry --full-refresh --vars '{"allow_full_refresh_protected": true}'
```

**Q: Do I need to run registry before every fact table run?**

No! The registry is incremental and persistent. Once it exists:
- Fact tables query it at compile time (automatic)
- Selector ensures it gets updated after each run (automatic)

---

**Related Documentation**:
- Registry model: `/Users/chris/Projects/dbt/nextgen_dbt/models/chains/evm/registries/int_evm_fact_chain_registry.sql`
- Macro using registry: `/Users/chris/Projects/dbt/nextgen_dbt/macros/combine_chains/build_evm_union_all_sql.sql`
- Predicate testing: `/Users/chris/Projects/dbt/nextgen_dbt/documentation/validation/PREDICATE_TESTING.md`
