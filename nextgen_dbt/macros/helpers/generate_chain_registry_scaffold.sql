{% macro generate_chain_registry_scaffold() %}
    {#-
        Generates scaffold CTE for chain registry from dbt_project.yml config.

        This macro eliminates the need for a seed file by dynamically generating
        the scaffold structure from vars.evm_chains configuration.

        Benefits:
        - Single source of truth (dbt_project.yml only)
        - No manual CSV maintenance
        - Idempotent from cold start
        - No config duplication

        Returns:
            SQL CTE with columns: fact_type, artemis_chain_id, chain_name

        Example output:
            select 'blocks' as fact_type, 'f38cb8...' as artemis_chain_id, 'ethereum' as chain_name
            union all
            select 'events', 'f38cb8...', 'ethereum'
            ...
    -#}

    {%- set evm_chains = var('evm_chains', []) -%}
    {%- set chain_id_map = get_artemis_chain_id_map() -%}

    {% if evm_chains|length == 0 %}
        {{ exceptions.raise_compiler_error("No EVM chains configured in vars.evm_chains") }}
    {% endif %}

    {%- set rows = [] -%}

    {#- Generate all (fact_type, chain) combinations from config -#}
    {% for chain in evm_chains %}
        {%- set chain_name = chain.name | lower -%}
        {%- set chain_id = chain_id_map.get(chain_name) -%}

        {% if chain_id is none %}
            {{ exceptions.raise_compiler_error(
                "Chain '" ~ chain_name ~ "' not found in get_artemis_chain_id_map(). " ~
                "Add it to macros/helpers/get_artemis_chain_id_map.sql"
            ) }}
        {% endif %}

        {%- set fact_types = chain.get('fact_types', ['blocks', 'events', 'traces', 'transactions']) -%}

        {% for fact_type in fact_types %}
            {%- set row = "select '" ~ fact_type ~ "' as fact_type, '" ~ chain_id ~ "' as artemis_chain_id, '" ~ chain_name ~ "' as chain_name" -%}
            {%- do rows.append(row) -%}
        {% endfor %}
    {% endfor %}

    {#- Output UNION ALL of all rows -#}
    {{ rows | join('\n    union all\n    ') }}

{% endmacro %}
