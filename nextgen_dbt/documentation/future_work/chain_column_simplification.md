# Chain Column Addition: Future Simplification

**Status**: Planned
**Priority**: Medium
**Impact**: Significant code simplification and maintainability improvement

## Executive Summary

Adding a `chain` column (human-readable chain name like "ethereum", "kaia", "abstract") to base tables will eliminate the need for static chain ID mappings and simplify incremental predicate macros. This document describes the current working solution, the technical challenges overcome, and the future simplification path.

## Current State (Working as of 2026-01-13)

### What Works Now

✅ **Incremental predicates with dynamic lookback days**
✅ **Chain-aware forced reprocessing** via `--vars '{"force_full_chains": ["ethereum"]}'`
✅ **Event-aware forced reprocessing** via `--vars '{"force_full_events": ["0xddf252ad..."]}'`
✅ **No recursion errors** in dbt config blocks

### Implementation Details

**Key Files**:
- `macros/incremental/build_chain_date_pred_filter.sql` - For blocks/transactions/traces
- `macros/incremental/build_chain_event_date_pred_filter.sql` - For events with topic_0 filtering
- `macros/helpers/get_artemis_chain_id_map.sql` - Static chain name → artemis_chain_id mapping
- `dbt_project.yml` - Chain ID mappings documented in vars section

**How It Works**:
```sql
-- User passes human-readable chain names:
dbt run --vars '{"force_full_chains": ["ethereum", "kaia"]}'

-- Macro looks up static IDs:
{% macro get_artemis_chain_id_map() %}
    {{ return({
        'ethereum': 'f38cb808e213b4972ff42b8af9a04bf6',
        'kaia': 'd9545e96092966f6949d02c0f0bddc3b',
        'abstract': 'f620499289ab02abf7a0b2c061ea3789'
    }) }}
{% endmacro %}

-- Generates SQL predicate:
dbt_internal_dest.block_date >= dateadd(day, -4, sysdate())
OR dbt_internal_dest.artemis_chain_id IN ('f38cb808e213b4972ff42b8af9a04bf6', 'd9545e96092966f6949d02c0f0bddc3b')
```

**Critical Design Pattern**:
All predicate macros use `return()` instead of printing output:

```sql
{% macro build_chain_date_pred_filter(lookback_days, force_full_chains=[]) %}
    {%- set clauses = [] -%}
    {%- do clauses.append(prefix ~ "block_date >= dateadd(day, -" ~ (lookback_days + 1) ~ ", sysdate())") -%}
    {# ... build other clauses ... #}
    {%- do return(clauses|join(" OR ")) -%}  {# CRITICAL: return(), not print #}
{% endmacro %}
```

**Why `return()` is Required**:
- Config blocks evaluate predicates during **parse time** (DAG construction)
- Macros that **print** output get re-rendered multiple times by dbt's templating engine
- Re-rendering causes infinite loops → "maximum recursion depth exceeded"
- Using `return()` provides a **single scalar string** immediately, preventing re-rendering

## The Problem We Solved

### Issue: Maximum Recursion Depth Exceeded

When calling macros in `config(incremental_predicates=[...])`, dbt would fail with:
```
Compilation Error: maximum recursion depth exceeded
```

### Root Causes Identified

1. **Printed Output vs Returned Values**
   - Macros that print template output (e.g., `{{ prefix }}block_date >= ...`) cause recursion
   - Config evaluation re-renders printed output → infinite loop
   - **Solution**: Use `return()` to provide scalar string values

2. **Dynamic Function Calls in Config Context**
   - Calling `var()`, `ref()`, `source()`, or `run_query()` inside macros during config evaluation
   - These functions need the DAG to be built, but the DAG is waiting on config to finish
   - **Solution**: Call `var()` in model files before config block, pass as parameters

3. **Table Lookups During Parse Time**
   - Original approach: Query `GOLD.CHAIN_METADATA.CHAINS` table to map chain names to IDs
   - Table references during config evaluation cause dependency loops
   - **Solution**: Use static Jinja dictionaries with hardcoded mappings

### Attempted Solutions (Failed)

❌ **Attempt 1**: Call `var('chain_ids')` inside macro
- Still caused recursion because `var()` is a function call during config evaluation

❌ **Attempt 2**: Pass `var('chain_ids')` as parameter from model
- Still caused recursion because the macro printed output instead of returning

❌ **Attempt 3**: Use `dbt_utils.generate_surrogate_key()` helper
- Still caused recursion because it's a function call during config evaluation

❌ **Attempt 4**: Use native `md5()` function
- Still caused recursion for same reason as dbt_utils

### Working Solution (Implemented)

✅ **Static dictionary macro** + **return() in predicate macros**

1. Created `get_artemis_chain_id_map()` that returns hardcoded dictionary
2. Rewrote predicate macros to use `return(clauses|join(" OR "))` instead of printing
3. Removed all function calls and table lookups from predicate macros
4. Result: Pure Jinja string manipulation with no DAG dependencies

## The Gap: Why We Need Static Mappings

### Current Data Model Limitation

**Base tables only have `artemis_chain_id` (MD5 hash), not `chain` (human-readable name)**:

```sql
-- Current schema:
CREATE TABLE fact_evm_events (
    artemis_chain_id VARCHAR,  -- 'f38cb808e213b4972ff42b8af9a04bf6'
    block_number NUMBER,
    ...
)

-- Missing column:
chain VARCHAR  -- 'ethereum', 'kaia', 'abstract'
```

**Why This Matters**:
- Users think in terms of chain names: "reprocess Ethereum"
- Predicates must filter on `artemis_chain_id`: `WHERE artemis_chain_id = 'f38cb808e213b4972ff42b8af9a04bf6'`
- Therefore, we need a mapping layer to translate names → IDs

**Current Workaround**:
- Hardcode MD5 values in `get_artemis_chain_id_map()` macro
- Maintain this mapping manually when adding new chains
- Risk of typos, drift from actual values in `dim_chains`

### How artemis_chain_id is Computed

```sql
-- In silver_chains_metadata.sql:
artemis_chain_id = dbt_utils.generate_surrogate_key(['chain', 'vm_type'])

-- Examples:
dbt_utils.generate_surrogate_key(['ethereum', 'evm']) → 'f38cb808e213b4972ff42b8af9a04bf6'
dbt_utils.generate_surrogate_key(['kaia', 'evm'])     → 'd9545e96092966f6949d02c0f0bddc3b'
dbt_utils.generate_surrogate_key(['abstract', 'evm']) → 'f620499289ab02abf7a0b2c061ea3789'
```

## Future State: Adding `chain` Column to Base Tables

### Planned Change

Add `chain` column to all base EVM tables:
- `models/chains/evm/*/bronze/*.sql` (raw → bronze transformation)
- `models/chains/evm/*/silver/*.sql` (bronze → silver transformation)
- `models/chains/evm/*/gold/*.sql` (silver → gold transformation)
- `models/chains/evm/all/*.sql` (gold → unified UNION ALL)

**Example Implementation**:
```sql
-- In bronze_ethereum_events.sql:
select
    block_number,
    block_timestamp,
    'ethereum' as chain,  -- NEW: Add literal chain name
    {{ dbt_utils.generate_surrogate_key(['\'ethereum\'', '\'evm\'']) }} as artemis_chain_id,
    ...
from {{ source('ethereum_flipside', 'fact_event_logs') }}
```

### Macro Simplification

**Before (Current State)**:
```sql
{% macro build_chain_date_pred_filter(lookback_days, force_full_chains=[]) %}
    {%- set prefix = "dbt_internal_dest." -%}
    {%- set chain_map = get_artemis_chain_id_map() -%}  # Needs static mapping
    {%- set clauses = [] -%}

    {%- do clauses.append(prefix ~ "block_date >= dateadd(day, -" ~ (lookback_days + 1) ~ ", sysdate())") -%}

    {%- if force_full_chains|length > 0 -%}
        {%- set chain_ids = [] -%}
        {%- for chain in force_full_chains -%}
            {%- set chain_id = chain_map.get(chain) -%}  # Lookup hash
            {%- if chain_id is none -%}
                {{ exceptions.raise_compiler_error("Chain not found: " ~ chain) }}
            {%- endif -%}
            {%- do chain_ids.append("'" ~ chain_id ~ "'") -%}
        {%- endfor -%}
        {%- do clauses.append(prefix ~ "artemis_chain_id IN (" ~ (chain_ids|join(", ")) ~ ")") -%}
    {%- endif -%}

    {%- do return(clauses|join(" OR ")) -%}
{% endmacro %}
```

**After (With `chain` Column)**:
```sql
{% macro build_chain_date_pred_filter(lookback_days, force_full_chains=[]) %}
    {%- set prefix = "dbt_internal_dest." -%}
    {%- set clauses = [] -%}

    {%- do clauses.append(prefix ~ "block_date >= dateadd(day, -" ~ (lookback_days + 1) ~ ", sysdate())") -%}

    {%- if force_full_chains|length > 0 -%}
        {# Direct filter on human-readable chain names - no mapping needed! #}
        {%- do clauses.append(prefix ~ "chain IN ('" ~ (force_full_chains|join("','")) ~ "')") -%}
    {%- endif -%}

    {%- do return(clauses|join(" OR ")) -%}
{% endmacro %}
```

**Lines of Code Reduction**:
- Remove entire `get_artemis_chain_id_map()` macro (~10 lines)
- Remove dictionary lookup logic (~8 lines per predicate macro)
- Remove error handling for missing chains (~4 lines per predicate macro)
- **Total reduction**: ~30-40 lines of code
- **Complexity reduction**: No manual maintenance of MD5 mappings

### Benefits of Adding `chain` Column

1. **Simpler Predicates**
   - Filter directly on chain name: `WHERE chain IN ('ethereum', 'kaia')`
   - No hash lookups, no static mappings to maintain

2. **Easier Debugging**
   - Compiled SQL shows readable chain names instead of MD5 hashes
   - Users can verify predicates at a glance

3. **No Maintenance Burden**
   - New chains automatically work without updating `get_artemis_chain_id_map()`
   - No risk of typos in hardcoded hash values

4. **Better Query Performance**
   - String comparison is faster than 32-character hash comparison
   - Snowflake can optimize `chain IN (...)` better than `artemis_chain_id IN (...)`

5. **Consistent with `dim_chains`**
   - Base tables match dimension table structure (chain + artemis_chain_id)
   - Easier joins, no confusion about which column to use

### Migration Path

**Step 1**: Add `chain` column to Bronze layer
- Update bronze models to include `'<chain_name>' as chain` literal
- Deploy and backfill historical data

**Step 2**: Propagate through Silver/Gold layers
- Carry `chain` column forward through all transformations
- Add to all UNION ALL operations

**Step 3**: Update predicate macros
- Change `artemis_chain_id IN (...)` to `chain IN (...)`
- Remove `get_artemis_chain_id_map()` macro
- Remove chain_ids from `dbt_project.yml` vars

**Step 4**: Testing
- Verify forced chain reprocessing: `dbt run --vars '{"force_full_chains": ["ethereum"]}'`
- Confirm predicates generate correct SQL
- Validate performance (should be same or better)

**Step 5**: Documentation Cleanup
- Update README and model documentation
- Remove references to static chain ID mappings
- Update examples to show direct chain name filtering

## Implementation Checklist

### When Adding `chain` Column

- [ ] Update all bronze models to add `chain` literal column
- [ ] Verify `chain` propagates through silver layer
- [ ] Verify `chain` propagates through gold layer
- [ ] Verify `chain` included in UNION ALL operations
- [ ] Update schema.yml to document `chain` column
- [ ] Update clustering to use `[chain, block_date]` instead of `[artemis_chain_id, block_date]` (optional)

### When Simplifying Macros

- [ ] Update `build_chain_date_pred_filter.sql` to filter on `chain`
- [ ] Update `build_chain_event_date_pred_filter.sql` to filter on `chain`
- [ ] Update `build_chain_date_cte_filter.sql` to filter on `chain`
- [ ] Update `build_chain_event_date_cte_filter.sql` to filter on `chain`
- [ ] Delete `macros/helpers/get_artemis_chain_id_map.sql`
- [ ] Remove `chain_ids` from `dbt_project.yml` vars section
- [ ] Update all macro documentation/comments
- [ ] Test forced chain reprocessing with updated macros
- [ ] Update this document's status to "Completed"

## Related Documentation

- **Incremental Predicates Rollout**: `documentation/code_reviews/incremental_predicates_rollout_status.md`
- **Recursion Issue Resolution**: `documentation/code_reviews/recursion_issue/`
  - `gemini_recursion_issue.md` - Analysis of dependency loops
  - `chatgpt_recursion_issue_feedback.md` - Solution using return()
- **Chain Registry**: `models/chains/evm/registries/int_evm_chain_registry.sql`
- **Chains Metadata**: `models/dimensions/chains/gold/gold_chains_metadata.sql`

## Appendix: Technical Deep Dive

### Why Config Block Evaluation is Different

**Parse Time** (when config runs):
- dbt builds the DAG (directed acyclic graph) of model dependencies
- No database connection established yet
- No tables exist in the compilation context
- Only pure Jinja operations are safe

**Runtime** (when SQL executes):
- DAG is fully built, dependencies resolved
- Database connection established
- Tables and views are queryable
- `ref()`, `source()`, `this`, `run_query()` all work

**The Trap**:
Using runtime-only features in parse-time config blocks causes:
1. dbt tries to resolve `ref()` → needs DAG → DAG waiting on config → recursion
2. dbt tries to execute subquery → no connection yet → error
3. dbt re-renders printed output → infinite template expansion → recursion

### Snowflake MERGE Predicate Syntax

**Valid Predicates**:
```sql
-- Column comparisons:
dbt_internal_dest.block_date >= dateadd(day, -4, sysdate())

-- Multi-column OR:
dbt_internal_dest.block_date >= ... OR dbt_internal_dest.chain IN ('ethereum', 'kaia')

-- Direct alias references:
dbt_internal_dest.artemis_chain_id = dbt_internal_source.artemis_chain_id
```

**Invalid Predicates**:
```sql
-- Subqueries referencing MERGE aliases (Snowflake limitation):
dbt_internal_dest.artemis_chain_id IN (
    SELECT DISTINCT artemis_chain_id FROM dbt_internal_source  -- ❌ Invalid
)

-- Error: Object 'DBT_INTERNAL_SOURCE' does not exist or not authorized
-- Snowflake interprets this as a table name, not the MERGE alias
```

### Performance Considerations

**Current State** (hash-based filtering):
```sql
WHERE dbt_internal_dest.artemis_chain_id IN ('f38cb808e213b4972ff42b8af9a04bf6', 'd9545e96092966f6949d02c0f0bddc3b')
-- Hash comparison: 32-character string equality
-- Clustering on artemis_chain_id works well
```

**Future State** (name-based filtering):
```sql
WHERE dbt_internal_dest.chain IN ('ethereum', 'kaia')
-- String comparison: 8-10 character string equality (shorter = faster)
-- Clustering on chain would be equally effective
```

**Expected Performance**: Similar or slightly better (shorter strings, more readable query plans)

---

**Document Version**: 1.0
**Last Updated**: 2026-01-13
**Author**: System (with human validation)
**Status**: Active - awaiting chain column addition to base tables
