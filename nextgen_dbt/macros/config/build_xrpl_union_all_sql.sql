{% macro build_xrpl_union_all_sql(fact_type) %}
{#-
    Config-driven UNION ALL generator for unified XRPL fact tables.

    Iterates xrpl_chains_config() and generates UNION ALL across all chains
    whose `enabled_facts` includes `fact_type`. Each chain produces a
    `select * from {{ ref(chain.model_ref ~ '_' ~ fact_type) }}` leg.

    Mirrors build_svm_union_all_sql exactly: no incremental/new-chain
    detection, no date filtering. XRPL _all/ models are views, so they
    re-read their per-chain Gold sources on every query. Keeping the macro
    simple makes the compiled SQL obvious.

    Validates enabled_facts ⊆ available_facts at compile time.

    Args:
        fact_type: Logical fact category — must match entries in a chain's
                   `available_facts` / `enabled_facts` lists. Examples:
                   'transactions', 'token_transfers', 'address_balances'.

    Usage:
        {{ build_xrpl_union_all_sql('token_transfers') }}
-#}

    {% set xrpl_chains = xrpl_chains_config() %}

    {% if xrpl_chains | length == 0 %}
        {{ exceptions.raise_compiler_error("No XRPL chains configured in xrpl_chains_config()") }}
    {% endif %}

    {#- Validate: enabled_facts must be a subset of available_facts -#}
    {% for chain in xrpl_chains %}
        {%- set available = chain.get('available_facts', []) -%}
        {%- for f in chain.get('enabled_facts', []) -%}
            {%- if f not in available -%}
                {{ exceptions.raise_compiler_error("xrpl_chains_config: chain '" ~ chain.name ~ "' has '" ~ f ~ "' in enabled_facts but not in available_facts") }}
            {%- endif -%}
        {%- endfor -%}
    {% endfor %}

    {#- Filter chains: include only those with fact_type in enabled_facts -#}
    {%- set active_chains = [] -%}
    {% for chain in xrpl_chains %}
        {%- if fact_type in chain.get('enabled_facts', []) -%}
            {%- do active_chains.append(chain) -%}
        {%- endif -%}
    {% endfor %}

    {% if active_chains | length == 0 %}
        {{ exceptions.raise_compiler_error("No XRPL chains enable fact_type '" ~ fact_type ~ "' in xrpl_chains_config()") }}
    {% endif %}

    {% for chain in active_chains %}
        {%- set model_name = chain.model_ref ~ "_" ~ fact_type -%}
        -- {{ chain.name | upper }}: {{ model_name }}
        select * from {{ ref(model_name) }}
        {% if not loop.last %}
        UNION ALL
        {% endif %}
    {% endfor %}

{% endmacro %}
