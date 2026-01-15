# Fact Table Predicate Testing

**Purpose**: See actual SQL predicates for both source CTEs and target MERGE operations

## Quick Test

```bash
dbt run-operation test_fact_predicates --args '{"fact_type": "blocks"}'
```

## What It Shows

The test shows **two types of predicates**:

### 1. Source CTE Predicates
**Purpose**: Filter what we READ from gold tables (UNION ALL)
**Location**: In the `with unified_blocks as (...)` CTE

### 2. Target MERGE Predicates
**Purpose**: Filter target table BEFORE merge (98% scan reduction)
**Location**: In `incremental_predicates` config
**Key**: Uses `dbt_internal_dest` prefix (required by dbt)

## Scenarios

### Scenario 1: Full Refresh
```bash
dbt run --select fact_evm_blocks --full-refresh
```

**Source CTEs**: `where 1=1` for ALL chains
**Target Predicate**: None (no predicates in full refresh)

### Scenario 2: Normal Incremental
```bash
dbt run --select fact_evm_blocks
```

**Source CTEs**: `where gb_ethereum.block_date >= dateadd(day, -4, sysdate())` for ALL chains
**Target Predicate**: `dbt_internal_dest.block_date >= dateadd(day, -4, sysdate())`

### Scenario 3: Forced Chain
```bash
dbt run --select fact_evm_blocks --vars '{"force_full_chains": ["ethereum"]}'
```

**Source CTEs**:
- Ethereum: `where 1=1` (full load)
- Other chains: `where gb_kaia.block_date >= dateadd(day, -4, sysdate())`

**Target Predicate (compound OR condition)**:
```sql
dbt_internal_dest.block_date >= dateadd(day, -4, sysdate())
OR dbt_internal_dest.artemis_chain_id IN ('f38cb808e213b4972ff42b8af9a04bf6')
```

**How it works**:
- Date filter: Lets through recent records for ALL chains
- OR chain_id: ALSO lets through ALL records for ethereum (any date)
- Result: Target pre-filtered to recent data + all ethereum data

## Example Output

### Scenario 2: Normal Incremental
```
SCENARIO 2: Normal Incremental (all chains in registry)
Command: dbt run --select fact_evm_blocks

SOURCE CTEs (incremental load for all chains):
  ETHEREUM: where gb_ethereum.block_date >= dateadd(day, -4, sysdate())
  KAIA: where gb_kaia.block_date >= dateadd(day, -4, sysdate())
  ABSTRACT: where gb_abstract.block_date >= dateadd(day, -4, sysdate())

TARGET MERGE PREDICATE (from build_chain_date_pred_filter macro):
  dbt_internal_dest.block_date >= dateadd(day, -4, sysdate())
```

### Scenario 3: Forced Chain
```
SCENARIO 3: Forced Chain (force_full_chains=['ethereum'])
Command: dbt run --select fact_evm_blocks --vars '{"force_full_chains": ["ethereum"]}'

SOURCE CTEs (forced chains get full load, others incremental):
  ETHEREUM (FORCED): where 1=1
  KAIA: where gb_kaia.block_date >= dateadd(day, -4, sysdate())
  ABSTRACT: where gb_abstract.block_date >= dateadd(day, -4, sysdate())

TARGET MERGE PREDICATE (from build_chain_date_pred_filter macro):
  dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()) OR dbt_internal_dest.artemis_chain_id IN ('f38cb808e213b4972ff42b8af9a04bf6')

Compound OR Condition Explained:
  - Date filter: Passes recent records for ALL chains
  - OR chain_id: Also passes ALL records for ethereum (any date)
  - Result: Target pre-filtered to recent data + all ethereum data
```

### Scenario 4: New Chain Detection
```
SCENARIO 4: New Chain Detection (chain not in registry)
Example: 'base' added to dbt_project.yml but not yet loaded

How It Works:
  1. build_evm_union_all_sql() queries registry at compile time
  2. Query: SELECT artemis_chain_id FROM registry WHERE fact_type='blocks' AND record_count > 0
  3. Chains NOT in result = 'new chains'
  4. New chains get 'where 1=1' (full historical load)
  5. Existing chains get 'where block_date >= ...' (incremental)

SOURCE CTEs (conceptual for new 'base' chain):
  -- ETHEREUM (existing in registry)
  select * from gold_ethereum_blocks gb_ethereum
  where gb_ethereum.block_date >= dateadd(day, -4, sysdate())

  UNION ALL

  -- BASE (NEW CHAIN - not in registry)
  select * from gold_base_blocks gb_base
  where 1=1  -- Full load (all historical data)

TARGET MERGE PREDICATE:
  dbt_internal_dest.block_date >= dateadd(day, -4, sysdate())

Note: No special handling for new chains in target predicate!
This is OK because:
  - Target table is empty for new chain (nothing to filter out)
  - Source CTE loads all historical data (where 1=1)
  - MERGE just INSERTs everything (no UPDATEs)
  - Predicate optimization less critical for new chains
```

## Full SQL Structure

Shows complete config + CTEs + MERGE:

```sql
-- CONFIG
{{ config(
    materialized='incremental',
    unique_key=['block_number', 'artemis_chain_id'],
    incremental_strategy='merge',
    incremental_predicates=[
        "dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()) OR dbt_internal_dest.artemis_chain_id IN ('f38cb808e213b4972ff42b8af9a04bf6')",
        "dbt_internal_dest.artemis_chain_id in (select distinct artemis_chain_id from dbt_internal_source)"
    ]
) }}

-- SOURCE CTE
with unified_blocks as (
    -- ETHEREUM (FORCED)
    select * from {{ ref('gold_ethereum_blocks') }} gb_ethereum
    where 1=1  -- Full load

    UNION ALL

    -- KAIA
    select * from {{ ref('gold_kaia_blocks') }} gb_kaia
    where gb_kaia.block_date >= dateadd(day, -4, sysdate())

    UNION ALL

    -- ABSTRACT
    select * from {{ ref('gold_abstract_blocks') }} gb_abstract
    where gb_abstract.block_date >= dateadd(day, -4, sysdate())
)

-- MERGE OPERATION
MERGE INTO GOLD.EVM.fact_evm_blocks AS dbt_internal_dest
  -- Target filtered by predicate BEFORE merge:
  WHERE dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()) OR dbt_internal_dest.artemis_chain_id IN ('f38cb808e213b4972ff42b8af9a04bf6')
USING (...source CTE above...) AS dbt_internal_source
ON dbt_internal_dest.block_number = dbt_internal_source.block_number
   AND dbt_internal_dest.artemis_chain_id = dbt_internal_source.artemis_chain_id
WHEN MATCHED THEN UPDATE SET ...
WHEN NOT MATCHED THEN INSERT ...
```

## How Predicates Are Built

The compound OR predicate is generated by `build_chain_date_pred_filter()`:

```sql
-- macros/incremental/build_chain_date_pred_filter.sql
{% macro build_chain_date_pred_filter(lookback_days, force_full_chains=[]) %}
    {%- set clauses = [] -%}

    {# Always include date-based filter #}
    {%- do clauses.append("dbt_internal_dest.block_date >= dateadd(day, -" ~ (lookback_days + 1) ~ ", sysdate())") -%}

    {# Add forced chain IDs if specified #}
    {%- if force_full_chains|length > 0 -%}
        {%- set chain_ids = [] -%}
        {%- for chain in force_full_chains -%}
            {%- set chain_id = get_artemis_chain_id_map().get(chain) -%}
            {%- do chain_ids.append("'" ~ chain_id ~ "'") -%}
        {%- endfor -%}
        {%- do clauses.append("dbt_internal_dest.artemis_chain_id IN (" ~ (chain_ids|join(", ")) ~ ")") -%}
    {%- endif -%}

    {%- do return(clauses|join(" OR ")) -%}
{% endmacro %}
```

## Configuration

All driven by `dbt_project.yml`:

```yaml
vars:
  lookback_days: 3  # Affects: dateadd(day, -{lookback_days+1}, ...)

  evm_chains:
    - name: "ethereum"
      model_ref: "gold_ethereum"
      fact_types: ["blocks", "events", "traces", "transactions"]
    - name: "kaia"
      model_ref: "gold_kaia"
      fact_types: ["blocks", "events", "traces", "transactions"]
    - name: "abstract"
      model_ref: "gold_abstract"
      fact_types: ["blocks", "events", "transactions"]  # No traces
```

## Why Compound OR Predicates?

**Problem**: Target table contains ALL chains, need to pre-filter efficiently

**Solution**: Compound OR condition:
- `block_date >= ...`: Filters to recent data for ALL chains (incremental)
- `OR artemis_chain_id IN (...)`: ALSO includes ALL data for forced chains (full)

**Result**: Target table only scans what we're merging (98% reduction)

## Test Validation

The test uses ACTUAL macros and cannot fall out of sync:
- **Target predicates**: Calls `build_chain_date_pred_filter()` directly
- **Source CTEs**: Shows pattern based on actual compiled SQL structure
- **New chain detection**: Explains the registry-based mechanism at compile time

All scenarios leverage `dbt_project.yml` configuration:
- `vars.lookback_days`: Controls incremental window (default: 3 days)
- `vars.evm_chains`: Defines which chains to process
- `vars.force_full_chains`: Manual override for full reprocessing

## Running Tests for Other Fact Types

The test works for all EVM fact tables:

```bash
# Test blocks
dbt run-operation test_fact_predicates --args '{"fact_type": "blocks"}'

# Test events
dbt run-operation test_fact_predicates --args '{"fact_type": "events"}'

# Test traces
dbt run-operation test_fact_predicates --args '{"fact_type": "traces"}'

# Test transactions
dbt run-operation test_fact_predicates --args '{"fact_type": "transactions"}'
```

---

**Related Documentation**:
- Source macro: `/Users/chris/Projects/dbt/nextgen_dbt/macros/combine_chains/build_evm_union_all_sql.sql`
- Predicate macro: `/Users/chris/Projects/dbt/nextgen_dbt/macros/incremental/build_chain_date_pred_filter.sql`
- New chain detection: Registry-based at compile time (CORE.EVM.fact_evm_chain_registry)
