The "Maximum Recursion Depth Exceeded" error in dbt, specifically when triggered from a config block, is almost always caused by one of two things: Dependency Loops (trying to access the graph while the graph is being built) or accidental self-reference in Jinja.

Based on your code and specifically your comment about the hardcoding ("I only have the hashed ID present... so I need some sort of lookup"), here is the diagnosis.

The Likely Cause: Implicit ref(), source(), or run_query()
While the hardcoded version you pasted looks safe, you mentioned you are trying to solve a lookup problem.

If you (or a previous version of this macro that is still cached/active) attempted to dynamically look up those Chain IDs using {{ ref() }}, {{ source() }}, or {{ run_query() }} inside the macro: This causes the recursion.

Why: The config() block runs at Parse Time to build the DAG (the graph of all models).

If you call a macro in config that tries to use ref() or run_query():

ref() needs the DAG to be built to work.

The DAG is currently waiting on this config to finish building.

Result: dbt enters an infinite loop trying to resolve the dependency.

Secondary Cause: Copy/Paste Logic Duplication
You noted: "This macro duplicates the logic from build_chain_event_date_cte_filter".

If you copied code from the CTE filter macro, you might have accidentally included:

A call to {{ this }}: Referencing {{ this }} inside a config block (via a macro) can trigger recursion as dbt tries to resolve the model's own config against its own unbuilt relation.

A recursive call: If you Copy/Pasted the code but forgot to change a function call, build_chain_event_date_pred_filter might be calling build_chain_event_date_cte_filter, which might refer back to the model or the pred filter, creating a loop.

The Solution: "Static" Lookup Macro
To fix the recursion and solve your "hard coding" problem properly, do not use ref() or SQL queries. Instead, move your mapping to a dedicated "Dictionary Macro."

This allows you to maintain the IDs in one place (solving the hardcoding/maintenance issue) without triggering DB calls or DAG dependency loops (solving the recursion).

Step 1: Create a specialized Lookup Macro
Create a new file macros/core/evm/get_chain_id_map.sql:

SQL

{% macro get_artemis_chain_id_map() %}
    {# Centralized map of Chain Names to Artemis IDs #}
    {{ return({
        'ethereum': 'f38cb808e213b4972ff42b8af9a04bf6',
        'kaia': 'd9545e96092966f6949d02c0f0bddc3b',
        'abstract': 'f620499289ab02abf7a0b2c061ea3789'
    }) }}
{% endmacro %}
Step 2: Update your Filter Macro to use it
Update build_chain_event_date_pred_filter to call this map. This is safe in config because it is pure Jinja (no DB calls).

SQL

{% macro build_chain_event_date_pred_filter(lookback_days, force_full_chains, force_full_events) %}
    {#- Get the centralized map -#}
    {%- set chain_map = get_artemis_chain_id_map() -%}
    {%- set prefix = "dbt_internal_dest." -%}

    {{ prefix }}block_date >= dateadd(day, -{{ lookback_days + 1 }}, sysdate())

    {% if force_full_chains|length > 0 %}
    OR {{ prefix }}artemis_chain_id IN (
        {%- for chain in force_full_chains -%}
            {#- robust check to ensure chain exists in map -#}
            {%- if chain in chain_map -%}
                '{{ chain_map[chain] }}'{{ "," if not loop.last }}
            {%- else -%}
                {#- Optional: Fail loudly or handle missing chains -#}
                'MISSING_CHAIN_ID'{{ "," if not loop.last }}
            {%- endif -%}
        {%- endfor -%}
    )
    {% endif %}

    {% if force_full_events|length > 0 %}
    OR {{ prefix }}topic_0 IN ({{ "'" + force_full_events|join("','") + "'" }})
    {% endif %}
{% endmacro %}
Step 3: Clean up the Model Config
Now your model config is clean, avoids recursion, and you have a single source of truth for Chain IDs.

SQL

{{ config(
    materialized="incremental",
    incremental_predicates=[
        build_chain_event_date_pred_filter(lookback_days, force_full_chains, force_full_events),
        "dbt_internal_dest.artemis_chain_id in (select distinct artemis_chain_id from dbt_internal_source)"
    ]
) }}
Summary of Fixes
Removed Recursion Risk: We ensured no ref, source, or this calls occur inside the macro used by config.

Solved Hardcoding: You now have a central get_artemis_chain_id_map macro. You can call this macro anywhere in your project (CTEs, predicates, other models) whenever you need to resolve a chain name to an ID.