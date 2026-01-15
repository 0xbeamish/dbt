# Fact Chain Registry Architecture - Handoff Document

## Executive Summary

The `int_evm_fact_chain_registry` is a persistent registry that tracks all chains ever seen per fact table type (blocks, events, traces, transactions). It solves the "time-bomb" problem where inactive chains incorrectly trigger full historical loads, and uses a seed-based bootstrap pattern to break circular dependencies between the registry and fact tables.

## The Problem We're Solving

### Problem 1: The Time-Bomb Bug

**Scenario**: A chain has no activity for longer than the `lookback_days` window:

```
Day 1-3:   Abstract chain has activity → exists in fact_evm_blocks
Day 4-30:  Abstract chain has zero blocks (testnet idle)
Day 31:    Abstract chain resumes activity
```

**Without Registry**:
- System thinks: "NEW CHAIN!"
- Triggers: Full historical load (all data since genesis)
- Impact: Massive compute waste, slow execution

**With Registry**:
- System knows: "EXISTING CHAIN (last seen Day 3)"
- Triggers: Incremental load (only Day 31+ data)
- Impact: Efficient, expected behavior

### Problem 2: Circular Dependency

**The Chicken-and-Egg Problem**:

```
fact_evm_blocks → queries registry for "is this chain new?"
                        ↓
    int_evm_fact_chain_registry → queries fact_evm_blocks for "what chains exist?"
                        ↓
                [CIRCULAR DEPENDENCY]
```

**Why This Happens**:
1. The `build_evm_union_all_sql()` macro queries the registry at **compile time** (via `run_query()`)
2. Fact tables call this macro to determine incremental vs full load per chain
3. Registry populates by reading from fact tables
4. On first run (dry start), neither exists → deadlock

**Traditional Solutions That Failed**:
- `load_relation()` checks: Still failed with "Object does not exist" errors
- Information schema checks: Added overhead, didn't fully solve the problem
- NULL CTE bootstrap pattern (from protocols): Still had compilation issues

## The Solution: Seed-Based Bootstrap

### Architecture Overview

```
┌─────────────────────────────────────────────────────────────────┐
│ Configuration Layer (dbt_project.yml)                           │
│                                                                  │
│  evm_chains:                                                     │
│    - name: "ethereum"                                            │
│      fact_types: ["blocks", "events", "traces", "transactions"] │
│    - name: "abstract"                                            │
│      fact_types: ["blocks", "events", "transactions"]           │
└─────────────────────────────────────────────────────────────────┘
                              ↓ (mirrors)
┌─────────────────────────────────────────────────────────────────┐
│ Seed Layer (fact_chain_registry_scaffold_seed.csv)              │
│                                                                  │
│  fact_type,chain_name                                            │
│  blocks,ethereum                                                 │
│  blocks,abstract                                                 │
│  events,ethereum                                                 │
│  ...                                                             │
│                                                                  │
│  ✅ Always exists (seeds run before models)                      │
│  ✅ Breaks circular dependency                                   │
└─────────────────────────────────────────────────────────────────┘
                              ↓ (scaffolds)
┌─────────────────────────────────────────────────────────────────┐
│ Registry Model (int_evm_fact_chain_registry)                    │
│                                                                  │
│  WITH scaffold AS (                                              │
│    SELECT fact_type, artemis_chain_id                            │
│    FROM seed                                                     │
│  ),                                                              │
│  actual_data AS (                                                │
│    SELECT * FROM fact_evm_blocks UNION ALL ...                   │
│  )                                                               │
│  SELECT s.*, a.metrics                                           │
│  FROM scaffold s LEFT JOIN actual_data a                         │
│                                                                  │
│  ✅ Complete structure guaranteed (from seed)                    │
│  ✅ Enriched with real data (when available)                     │
│  ✅ NULL metrics on first run (acceptable)                       │
└─────────────────────────────────────────────────────────────────┘
                              ↓ (queried by)
┌─────────────────────────────────────────────────────────────────┐
│ Macro (build_evm_union_all_sql)                                 │
│                                                                  │
│  {% set existing_chains_query %}                                 │
│    SELECT DISTINCT artemis_chain_id                              │
│    FROM CORE.EVM.int_evm_fact_chain_registry                     │
│    WHERE fact_type = '{{ fact_type }}'                           │
│  {% endset %}                                                    │
│                                                                  │
│  ✅ Registry always exists (from seed)                           │
│  ✅ Returns existing chains or empty set                         │
└─────────────────────────────────────────────────────────────────┘
                              ↓ (used by)
┌─────────────────────────────────────────────────────────────────┐
│ Fact Tables (fact_evm_*)                                         │
│                                                                  │
│  unified_blocks AS (                                             │
│    {{ build_evm_union_all_sql('blocks') }}                       │
│  )                                                               │
│                                                                  │
│  ✅ New chains → Full load                                       │
│  ✅ Existing chains → Incremental load                           │
└─────────────────────────────────────────────────────────────────┘
```

### Key Design Decisions

1. **Seed Breaks the Cycle**
   - Seeds materialize before any models run (dbt guarantee)
   - Registry always has complete structure (even when fact tables don't exist)
   - Eliminates "Object does not exist" errors

2. **Left Join Pattern**
   - Scaffold (from seed) ensures all valid (fact_type, chain) combinations exist
   - Actual data (from fact tables) provides metrics when available
   - NULL metrics on first run are acceptable (registry still queryable)

3. **Configuration Mirroring**
   - Seed manually mirrors `evm_chains.fact_types` configuration
   - Intentional duplication for clarity and independence
   - Both must be updated when adding chains or changing fact type support

4. **Fully Qualified Table Name**
   - Macro uses `CORE.EVM.int_evm_fact_chain_registry` instead of `ref()`
   - Avoids adding registry to DAG dependencies of fact tables
   - Registry still in DAG (via seed dependency), but doesn't create cycle

## Implementation Details

### File Structure

```
models/chains/evm/registries/
├── int_evm_fact_chain_registry.sql    # Registry model
└── seed/
    ├── fact_chain_registry_scaffold_seed.csv  # Bootstrap scaffold
    └── schema.yml                              # Seed documentation

macros/combine_chains/
└── build_evm_union_all_sql.sql        # Dynamic UNION ALL macro

models/chains/evm/all/
├── fact_evm_blocks.sql                # Uses macro
├── fact_evm_events.sql                # Uses macro
├── fact_evm_traces.sql                # Uses macro
└── fact_evm_transactions.sql          # Uses macro

dbt_project.yml
└── vars.evm_chains                    # Source of truth for chains
```

### Key Files

#### 1. Registry Model
**Path**: `models/chains/evm/registries/int_evm_fact_chain_registry.sql`

**Purpose**: Maintains persistent record of all chains ever seen per fact type

**Key CTEs**:
- `scaffold`: Seed-based structure (always exists)
- `existing_registry`: Incremental history from {{ this }}
- `blocks_chains`, `events_chains`, etc.: Live data from fact tables (with `load_relation()` checks)
- `actual_data`: UNION ALL of above
- Final SELECT: Left join scaffold with actual_data

**Config**:
```sql
materialized='incremental'
unique_key=['fact_type', 'artemis_chain_id']
incremental_strategy='merge'
merge_exclude_columns=['first_seen_at']  -- Preserve initial timestamp
tags=["protect_from_full_refresh"]
```

#### 2. Seed File
**Path**: `models/chains/evm/registries/seed/fact_chain_registry_scaffold_seed.csv`

**Structure**:
```csv
fact_type,chain_name
blocks,ethereum
blocks,kaia
blocks,abstract
events,ethereum
...
```

**Maintenance**: Update when adding chains or changing fact type support

#### 3. Dynamic UNION ALL Macro
**Path**: `macros/combine_chains/build_evm_union_all_sql.sql`

**Signature**:
```sql
{% macro build_evm_union_all_sql(
    fact_type,
    lookback_days=none,
    force_full_chains=[]
) %}
```

**Logic**:
1. Read `evm_chains` from `dbt_project.yml`
2. Filter chains by `fact_types` (e.g., Abstract has no traces)
3. Query registry to get existing chains for this fact type
4. For each chain:
   - If NEW (not in registry): `where 1=1` (full load)
   - If EXISTING: `where {{ build_chain_date_cte_filter(...) }}` (incremental)
5. Generate UNION ALL SQL

**Registry Query** (compile time):
```sql
{% set existing_chains_query %}
    SELECT DISTINCT artemis_chain_id
    FROM CORE.EVM.int_evm_fact_chain_registry  -- Fully qualified (no ref)
    WHERE fact_type = '{{ fact_type }}'
{% endset %}
{% set existing_chain_results = run_query(existing_chains_query) %}
```

#### 4. Fact Tables
**Path**: `models/chains/evm/all/fact_evm_*.sql`

**Pattern**:
```sql
{% set lookback_days = var('lookback_days', 3) %}
{% set force_full_chains = var('force_full_chains', []) %}

{{ config(
    materialized='incremental',
    incremental_predicates=[
        build_chain_date_pred_filter(lookback_days, force_full_chains)
    ]
) }}

with unified_blocks as (
    {{ build_evm_union_all_sql(
        'blocks',
        lookback_days=lookback_days,
        force_full_chains=force_full_chains
    ) }}
)

select * from unified_blocks
```

### Configuration Management

#### Adding a New Chain (with all fact types)

**Example**: Adding Base chain with all fact types

1. **Update `dbt_project.yml`**:
```yaml
vars:
  evm_chains:
    - name: "base"
      model_ref: "gold_base"
      fact_types: ["blocks", "events", "traces", "transactions"]
```

2. **Update seed** (`fact_chain_registry_scaffold_seed.csv`):
```csv
blocks,base
events,base
traces,base
transactions,base
```

3. **Run seeds and registry**:
```bash
dbt seed --select fact_chain_registry_scaffold_seed
dbt run --select int_evm_fact_chain_registry
```

4. **Run fact tables** (will detect Base as new chain → full load):
```bash
dbt run --select fact_evm_blocks fact_evm_events fact_evm_traces fact_evm_transactions
```

#### Adding a New Chain (without traces)

**Example**: Adding Optimism chain (no traces available)

1. **Update `dbt_project.yml`**:
```yaml
vars:
  evm_chains:
    - name: "optimism"
      model_ref: "gold_optimism"
      fact_types: ["blocks", "events", "transactions"]  # No traces
```

2. **Update seed**:
```csv
blocks,optimism
events,optimism
transactions,optimism
```

3. Traces will automatically be excluded from `fact_evm_traces` UNION ALL

#### Removing a Chain's Fact Type Support

**Example**: Abstract stops providing traces

1. **Update `dbt_project.yml`**:
```yaml
- name: "abstract"
  fact_types: ["blocks", "events", "transactions"]  # Removed traces
```

2. **Update seed** (remove `traces,abstract` row)

3. **Registry preserves history** (won't delete existing traces,abstract record)
   - This is CORRECT behavior (historical record of when traces existed)
   - Macro will stop including Abstract in traces UNION ALL

## Related Patterns and Files

### Similar Pattern: Event Signature Registry

**Path**: `models/core/registries/int_evm_event_signature_registry.sql`

**Key Difference**: No circular dependency
- Flow: `fact_evm_events` → `int_evm_event_signature_registry` → `fact_evm_decoded_events`
- Registry only read by DOWNSTREAM models, not source models
- No need for seed-based bootstrap

**Lesson**: Seed pattern only needed when registry is queried by the same models it reads from

### Protocols Type 2 SCD Pattern

**Path**: `models/dimensions/protocols/silver/silver_protocols.sql`

**Pattern Borrowed**: NULL CTE with `WHERE FALSE` for bootstrap
```sql
{% if is_incremental() %}
    select * from {{ this }}
{% else %}
    select null::varchar as col where false
{% endif %}
```

**Why We Went Further**: Type 2 SCD pattern wasn't enough for circular dependency
- Still had "Object does not exist" errors on first run
- Seed-based approach guarantees table existence before ANY model runs

### Future Work: Chain Column Simplification

**Path**: `documentation/future_work/chain_column_simplification.md`

**Related Temporary Code**: Static chain ID mappings
- `macros/helpers/get_artemis_chain_id_map.sql`
- `vars.chain_ids` in `dbt_project.yml`

**Once base tables have `chain` column**, predicates can filter directly on chain name instead of looking up artemis_chain_id hash values.

## Execution Order

### First Run (Dry Start - No Tables Exist)

```bash
# 1. Load seeds (dbt guarantees this runs first)
dbt seed --select fact_chain_registry_scaffold_seed

# 2. Build registry (queries seed, fact tables don't exist yet → NULL metrics)
dbt run --select int_evm_fact_chain_registry

# 3. Build fact tables (queries registry, detects all chains as NEW → full load)
dbt run --select fact_evm_blocks fact_evm_events fact_evm_traces fact_evm_transactions

# 4. Update registry with actual data (now has real metrics)
dbt run --select int_evm_fact_chain_registry
```

### Normal Incremental Run

```bash
# Registry and fact tables run in any order (no circular dependency)
dbt run --select int_evm_fact_chain_registry fact_evm_blocks fact_evm_events fact_evm_traces fact_evm_transactions
```

### Adding a New Chain

```bash
# 1. Update dbt_project.yml and seed CSV

# 2. Reload seed
dbt seed --select fact_chain_registry_scaffold_seed

# 3. Update registry (adds new chain with NULL metrics)
dbt run --select int_evm_fact_chain_registry

# 4. Run fact tables (macro detects new chain → full load for that chain only)
dbt run --select fact_evm_blocks  # Other chains still incremental

# 5. Update registry with actual data
dbt run --select int_evm_fact_chain_registry
```

## Monitoring and Validation

### Check Registry Contents

```sql
SELECT
    fact_type,
    artemis_chain_id,
    first_seen_at,
    last_seen_at,
    record_count,
    last_processed_at
FROM CORE.EVM.int_evm_fact_chain_registry
ORDER BY fact_type, artemis_chain_id;
```

**Expected**: One row per (fact_type, chain) combination in seed

### Validate Seed Matches Config

```sql
-- Get chains from seed
SELECT DISTINCT chain_name, fact_type
FROM {{ ref('fact_chain_registry_scaffold_seed') }}
ORDER BY chain_name, fact_type;

-- Compare with dbt_project.yml vars.evm_chains
```

### Monitor New Chain Detection

```sql
-- Check which chains are considered "new" (no activity yet)
SELECT
    fact_type,
    artemis_chain_id,
    first_seen_at,
    record_count
FROM CORE.EVM.int_evm_fact_chain_registry
WHERE record_count = 0 OR first_seen_at IS NULL
ORDER BY fact_type, artemis_chain_id;
```

## Troubleshooting

### Error: "Object does not exist" during compilation

**Cause**: Registry table doesn't exist yet (first run)

**Solution**: Run seed first, then registry:
```bash
dbt seed --select fact_chain_registry_scaffold_seed
dbt run --select int_evm_fact_chain_registry
```

### Issue: Chain not appearing in fact table UNION ALL

**Checklist**:
1. Chain in `dbt_project.yml` `evm_chains`?
2. Fact type in chain's `fact_types` list?
3. Chain in seed CSV?
4. Seed reloaded after changes? (`dbt seed --select fact_chain_registry_scaffold_seed`)
5. Registry updated? (`dbt run --select int_evm_fact_chain_registry`)

### Issue: Chain incorrectly triggering full load every run

**Cause**: Chain not in registry (being treated as new every time)

**Solution**: Check registry has entry for (fact_type, chain):
```sql
SELECT * FROM CORE.EVM.int_evm_fact_chain_registry
WHERE fact_type = 'blocks' AND artemis_chain_id = '<chain_id>';
```

If missing, ensure:
1. Chain in seed CSV
2. Seed loaded
3. Registry ran successfully

## Future Considerations

### When Base Tables Get `chain` Column

**Current**: Filter on `artemis_chain_id` (MD5 hash)
**Future**: Filter directly on `chain` name

**Impact on Registry**:
- Registry can store `chain_name` instead of (or in addition to) `artemis_chain_id`
- Seed already uses `chain_name`, so minimal changes needed
- Predicate macros simplify (see `chain_column_simplification.md`)

### Scaling to 100+ Chains

**Current**: ~40 rows (4 fact types × 10 chains)
**Future**: ~400 rows (4 fact types × 100 chains)

**Performance**: Still negligible
- Registry queries are simple scans on tiny table
- Compiled at parse time (no runtime overhead on fact tables)

**Seed Maintenance**: Consider generating CSV from `evm_chains` config via macro or script

### Alternative: Dynamic Seed Generation

Instead of manually maintaining seed CSV, generate it from `evm_chains`:

```python
# dbt_scripts/generate_registry_scaffold_seed.py
import yaml

with open('dbt_project.yml') as f:
    config = yaml.safe_load(f)

with open('models/chains/evm/registries/seed/fact_chain_registry_scaffold_seed.csv', 'w') as f:
    f.write('fact_type,chain_name\n')
    for chain in config['vars']['evm_chains']:
        for fact_type in chain['fact_types']:
            f.write(f"{fact_type},{chain['name']}\n")
```

Run via pre-commit hook or CI to keep seed in sync with config.

## Key Takeaways

1. **Seed-based bootstrap breaks circular dependencies** without complicated NULL CTE logic
2. **Registry prevents time-bomb bugs** by maintaining permanent chain history
3. **Configuration is intentionally duplicated** (dbt_project.yml + seed) for clarity
4. **Fully qualified table names** (vs `ref()`) avoid DAG cycles while maintaining queryability
5. **Pattern is reusable** for other multi-chain registry scenarios

## Questions for Future Sessions

- Should we auto-generate the seed from `evm_chains` config?
- When `chain` column is added, should registry switch to using `chain_name` as part of unique_key?
- Should we add a test that validates seed matches `evm_chains` configuration?
- Do we need monitoring/alerting for when new chains appear in registry?

## Links and References

### Models
- Registry: `models/chains/evm/registries/int_evm_fact_chain_registry.sql`
- Seed: `models/chains/evm/registries/seed/fact_chain_registry_scaffold_seed.csv`
- Fact Tables: `models/chains/evm/all/fact_evm_{blocks,events,traces,transactions}.sql`

### Macros
- UNION ALL Generator: `macros/combine_chains/build_evm_union_all_sql.sql`
- Predicate Filters: `macros/incremental/build_chain_date_pred_filter.sql`
- Chain ID Map (temporary): `macros/helpers/get_artemis_chain_id_map.sql`

### Configuration
- Chain Config: `dbt_project.yml` (vars.evm_chains)
- Seed Paths: `dbt_project.yml` (seed-paths)

### Related Documentation
- Chain Column Simplification: `documentation/future_work/chain_column_simplification.md`
- Event Signature Registry (comparison): `models/core/registries/int_evm_event_signature_registry.sql`

---

**Document Version**: 1.0
**Last Updated**: 2026-01-14
**Author**: Claude Code Session (feature/nextgen-stablecoin-refactor)
**Status**: Production Implementation
