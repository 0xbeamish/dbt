{% macro build_tvm_union_all_sql(fact_type) %}
{#-
    Config-driven UNION ALL generator for unified TVM fact tables.

    Iterates tvm_chains_config() and generates UNION ALL across all chains
    whose `enabled_facts` includes `fact_type`. Each chain produces a
    `select * from {{ ref(chain.model_ref ~ '_' ~ fact_type) }}` leg.

    Mirrors build_svm_union_all_sql exactly: no incremental/new-chain
    detection and no date filtering — TVM _all/ models are views, so they
    re-read their sources on every query. Keeping the macro simple makes the
    compiled SQL obvious.

    Validates enabled_facts ⊆ available_facts at compile time.

    Args:
        fact_type: Logical fact category — must match entries in a chain's
                   `available_facts` / `enabled_facts` lists. Examples:
                   'blocks', 'transactions', 'token_transfers',
                   'native_transfers'.

    Usage:
        {{ build_tvm_union_all_sql('token_transfers') }}
-#}

    {% set tvm_chains = tvm_chains_config() %}

    {% if tvm_chains | length == 0 %}
        {{ exceptions.raise_compiler_error("No TVM chains configured in tvm_chains_config()") }}
    {% endif %}

    {#- Validate: enabled_facts must be a subset of available_facts -#}
    {% for chain in tvm_chains %}
        {%- set available = chain.get('available_facts', []) -%}
        {%- for f in chain.get('enabled_facts', []) -%}
            {%- if f not in available -%}
                {{ exceptions.raise_compiler_error("tvm_chains_config: chain '" ~ chain.name ~ "' has '" ~ f ~ "' in enabled_facts but not in available_facts") }}
            {%- endif -%}
        {%- endfor -%}
    {% endfor %}

    {#- Filter chains: include only those with fact_type in enabled_facts -#}
    {%- set active_chains = [] -%}
    {% for chain in tvm_chains %}
        {%- if fact_type in chain.get('enabled_facts', []) -%}
            {%- do active_chains.append(chain) -%}
        {%- endif -%}
    {% endfor %}

    {% if active_chains | length == 0 %}
        {{ exceptions.raise_compiler_error("No TVM chains enable fact_type '" ~ fact_type ~ "' in tvm_chains_config()") }}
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
