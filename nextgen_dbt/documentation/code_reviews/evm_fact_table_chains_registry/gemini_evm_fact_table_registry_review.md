# Code Review: EVM Data Architecture & Registry Process

**Date:** 2026-01-14
**Topic:** Incremental Loading Strategy for Unified Blockchain Models

## Executive Summary

The current architecture implements a sophisticated "Active Metadata" pattern to handle multi-chain ingestion. However, using a secondary registry table to control the *logic* of the primary ingestion introduces unnecessary fragility and potential circular dependencies.

**Core Recommendation:** Move from "Registry-Driven Control" to "Direct Target Inspection."

Leverage the fact that the data is already in Snowflake. Instead of asking a registry table "What data do I have?", ask the destination table directly. This removes the circular dependency, eliminates state lag, and simplifies the DAG.

---

## 1. The "Direct Inspection" Optimization (Recommended)

**Issue:**
The current `build_evm_union_all_sql` macro relies on `int_evm_fact_chain_registry`. This requires the registry to run *before* the fact table, but the registry depends on the fact table's data (via post-hooks). This is a "Chicken and Egg" orchestration problem that risks running with stale metadata.

**Solution:**
Since `fact_evm_events` is clustered by `artemis_chain_id`, Snowflake can return `SELECT DISTINCT artemis_chain_id` almost instantly (metadata scan). We can check the destination table directly during compilation.

### Revised Macro: `macros/build_evm_union_all_sql.sql`

```jinja
{% macro build_evm_union_all_sql(
    fact_type,
    lookback_days=none,
    force_full_chains=[]
) %}
    {% set evm_chains = var('evm_chains', []) %}
    {% set actual_lookback_days = lookback_days if lookback_days is not none else var('lookback_days', 3) %}
    {% set actual_force_chains = force_full_chains if force_full_chains|length > 0 else var('force_full_chains', []) %}

    {# --- 1. DETECT EXISTING CHAINS (DIRECT INSPECTION) --- #}
    {% set existing_chain_ids = [] %}
    
    {% if is_incremental() and execute %}
        {# Check if the destination table physically exists #}
        {% set target_relation = this %} 
        {% set relation_exists = adapter.get_relation(
            database=this.database,
            schema=this.schema,
            identifier=this.name
        ) %}

        {% if relation_exists is not none %}
            {# Query the DISTINCT IDs directly from the target. #}
            {# Because of Clustering, this is a metadata-only operation in Snowflake (Fast). #}
            {% set existing_chains_query %}
                select distinct artemis_chain_id
                from {{ target_relation }}
            {% endset %}

            {% set existing_chain_results = run_query(existing_chains_query) %}
            {% if existing_chain_results | length > 0 %}
                {% set existing_chain_ids = existing_chain_results.columns[0].values() %}
            {% endif %}
        {% endif %}
    {% endif %}

    {# --- 2. MAP CONFIGURATION --- #}
    {% set chain_id_map = get_artemis_chain_id_map() %}
    
    {# Calculate forced IDs #}
    {% set forced_chain_ids = [] %}
    {% for chain_name in actual_force_chains %}
        {% set chain_id = chain_id_map.get(chain_name | lower) %}
        {% if chain_id %}
            {% do forced_chain_ids.append(chain_id) %}
        {% endif %}
    {% endfor %}

    {# --- 3. BUILD UNIONS --- #}
    {%- set chains_with_fact_type = [] -%}
    {% for chain in evm_chains %}
        {%- set supported_fact_types = chain.get('fact_types', ['blocks', 'events', 'traces', 'transactions']) -%}
        {%- if fact_type in supported_fact_types -%}
            {%- do chains_with_fact_type.append(chain) -%}
        {%- endif -%}
    {% endfor %}

    {% for chain in chains_with_fact_type %}
        {%- set table_alias = "g" ~ fact_type[0] ~ "_" ~ chain.name -%}
        {%- set model_name = chain.model_ref ~ "_" ~ fact_type -%}
        {%- set chain_artemis_id = chain_id_map.get(chain.name | lower) -%}

        {%- set is_new_chain = chain_artemis_id not in existing_chain_ids -%}
        
        select * from {{ ref(model_name) }} {{ table_alias }}
        {% if not is_incremental() %}
            where 1=1
        {% else %}
            {% if is_new_chain %}
                where 1=1  -- New Chain: Full History Load
            {% else %}
                where {{ build_chain_date_cte_filter(actual_lookback_days, actual_force_chains, table_alias) }}
            {% endif %}
        {% endif %}

        {% if not loop.last %} UNION ALL {% endif %}
    {% endfor %}
{% endmacro %}
```

---

## 2. Hardening the Safety Predicate

**Issue:**
The current macro `build_chain_date_pred_filter` defaults to returning `1=1` if the registry is missing.
**Risk:** If the registry is accidentally dropped or connectivity fails, the `MERGE` operation will perform a full table scan on `fact_events` (likely Terabytes of data). This is a "Time Bomb."

**Solution:**
If metadata is unavailable, default to the *safest* option: The Standard Lookback. It is better to process 3 days of data redundantly than to scan 5 years of history accidentally.

### Revised Macro: `macros/build_chain_date_pred_filter.sql`

```jinja
{% macro build_chain_date_pred_filter(lookback_days, force_full_chains=[]) %}
    {%- set prefix = "dbt_internal_dest." -%}
    
    {# --- REMOVED REGISTRY DEPENDENCY FOR PREDICATE --- #}
    {# We only need the registry/forced chains for the CTE filter (Source side). #}
    {# For the Merge Predicate (Destination side), we simply need to cover the window. #}
    
    {# Build list of clauses #}
    {%- set clauses = [] -%}

    {# 1. Standard Lookback (Always Safe) #}
    {%- do clauses.append(prefix ~ "block_date >= dateadd(day, -" ~ (lookback_days + 1) ~ ", sysdate())") -%}

    {# 2. Forced Chains (Optional) #}
    {%- if force_full_chains|length > 0 -%}
        {%- set chain_map = get_artemis_chain_id_map() -%}
        {%- set chain_ids = [] -%}
        {%- for chain in force_full_chains -%}
            {%- set chain_id = chain_map.get(chain) -%}
            {%- do chain_ids.append("'" ~ chain_id ~ "'") -%}
        {%- endfor -%}
        
        {# OR the forced chains #}
        {%- do clauses.append(prefix ~ "artemis_chain_id IN (" ~ (chain_ids|join(", ")) ~ ")") -%}
    {%- endif -%}

    {%- do return(clauses|join(" OR ")) -%}
{% endmacro %}
```

---

## 3. If You Keep the Registry (Path A)

If you prefer to keep the `int_evm_fact_chain_registry` as the driver for logic, you **must** explicitly define the DAG relationship. dbt is unaware that your Fact model reads the Registry at compile time.

**Required Change in `fact_evm_events.sql`:**

```sql
-- You must add this comment to force dbt to run the registry first
-- depends_on: {{ ref('int_evm_fact_chain_registry') }}

{{ config(
    materialized="incremental",
    ...
) }}
```

## Summary of Benefits

| Feature | Registry-Driven (Current) | Direct Inspection (Proposed) |
| :--- | :--- | :--- |
| **Dependency** | Circular (Fact <-> Registry) | Linear (Fact -> Target Table) |
| **State** | Lagged (updates after run) | Real-time (current table state) |
| **New Chain Speed** | Depends on Registry update | Instant (not in table = new) |
| **Failure Mode** | Registry missing = Full Scan | Target missing = Full Load |