{% macro build_evm_union_all_sql(
    fact_type,
    lookback_days=none,
    force_full_chains=[]
) %}
    {#-
        CONFIG-DRIVEN UNION ALL GENERATOR - With Direct Target Table Inspection

        Generates UNION ALL queries for unified EVM fact tables from dbt_project.yml config.

        Queries target table ({{ this }}) directly to detect new vs existing chains:
        - New chains (not in target table): Full load (where 1=1)
        - Existing chains (in target table): Incremental load (date-based filtering)
        - Cold start (target doesn't exist): All chains use FULL LOAD (correct for first run)

        Key Features:
        ✅ Automatic new chain detection via target table query
        ✅ No registry dependency (simpler architecture)
        ✅ No post-hooks needed
        ✅ Works correctly on same run when chain is added
        ✅ Fast (metadata-only scan on clustered artemis_chain_id)
        ✅ Gracefully handles cold start
        ✅ No seed file dependency
        ✅ Supports forced chain reprocessing

        Args:
            fact_type: Type of fact table ('blocks', 'events', 'traces', 'transactions')
            lookback_days: Number of days to look back (default: uses var('lookback_days'))
            force_full_chains: List of chain names to force full reprocessing (default: uses var('force_full_chains'))

        Returns:
            SQL UNION ALL statements with explicit is_incremental checks for each chain

        Usage:
            unified_blocks as (
                {{ build_evm_union_all_sql('blocks') }}
            )
    -#}
    {% set evm_chains = var('evm_chains', []) %}
    {% set actual_lookback_days = lookback_days if lookback_days is not none else var('lookback_days', 3) %}
    {% set actual_force_chains = force_full_chains if force_full_chains|length > 0 else var('force_full_chains', []) %}

    {% if evm_chains|length == 0 %}
        {{ exceptions.raise_compiler_error("No EVM chains configured in vars.evm_chains") }}
    {% endif %}

    {#- Query TARGET TABLE directly to detect new vs existing chains -#}
    {#- SIMPLIFIED: No registry dependency, no post-hooks needed -#}
    {#- Queries {{ this }} (the table being built) instead of separate registry -#}
    {% set existing_chain_ids = [] %}

    {% if is_incremental() and execute %}
        {#- Query target table for chains that already exist -#}
        {#- Fast: artemis_chain_id is clustered, so this is metadata-only scan -#}
        {% set existing_chains_query %}
            select distinct artemis_chain_id
            from {{ this }}
        {% endset %}

        {% set existing_chain_results = run_query(existing_chains_query) %}
        {% if existing_chain_results | length > 0 %}
            {% set existing_chain_ids = existing_chain_results.columns[0].values() %}
            {{ log("INFO: Found " ~ existing_chain_ids|length ~ " existing chains in target table for " ~ fact_type ~ ": " ~ existing_chain_ids|join(", "), info=true) }}
        {% else %}
            {{ log("INFO: No existing chains found in target. All chains will use FULL LOAD (cold start behavior).", info=true) }}
        {% endif %}
    {% endif %}

    {#- Get forced chain IDs from names -#}
    {% set chain_id_map = get_artemis_chain_id_map() %}
    {% set forced_chain_ids = [] %}
    {% if actual_force_chains|length > 0 %}
        {% for chain_name in actual_force_chains %}
            {% set chain_id = chain_id_map.get(chain_name | lower) %}
            {% if chain_id %}
                {% do forced_chain_ids.append(chain_id) %}
            {% else %}
                {{ exceptions.raise_compiler_error(
                    "Forced chain '" ~ chain_name ~ "' not found in chain_id_map. " ~
                    "Add it to macros/helpers/get_artemis_chain_id_map.sql"
                ) }}
            {% endif %}
        {% endfor %}
    {% endif %}

    {%- set chains_with_fact_type = [] -%}
    {% for chain in evm_chains %}
        {#- Check if this chain supports the requested fact type -#}
        {%- set supported_fact_types = chain.get('fact_types', ['blocks', 'events', 'traces', 'transactions']) -%}
        {%- if fact_type in supported_fact_types -%}
            {%- do chains_with_fact_type.append(chain) -%}
        {%- endif -%}
    {% endfor %}

    {% if chains_with_fact_type|length == 0 %}
        {{ exceptions.raise_compiler_error("No chains configured with fact_type '" ~ fact_type ~ "' in vars.evm_chains") }}
    {% endif %}

    {#- Log summary of new chains for visibility -#}
    {% if is_incremental() and execute %}
        {%- set new_chain_names = [] -%}
        {%- set incremental_chain_names = [] -%}
        {% for chain in chains_with_fact_type %}
            {%- set chain_artemis_id = chain_id_map.get(chain.name | lower) -%}
            {%- set is_forced = chain_artemis_id in forced_chain_ids -%}
            {% if chain_artemis_id not in existing_chain_ids %}
                {%- do new_chain_names.append(chain.name ~ (" (FORCED)" if is_forced else "")) -%}
            {% else %}
                {%- do incremental_chain_names.append(chain.name ~ (" (FORCED)" if is_forced else "")) -%}
            {% endif %}
        {% endfor %}
        {% if new_chain_names|length > 0 %}
            {{ log("INFO: NEW chains (full load): " ~ new_chain_names|join(", "), info=true) }}
        {% endif %}
        {% if incremental_chain_names|length > 0 %}
            {{ log("INFO: Incremental chains (lookback=" ~ actual_lookback_days ~ " days): " ~ incremental_chain_names|join(", "), info=true) }}
        {% endif %}
    {% endif %}

    {% for chain in chains_with_fact_type %}
        {%- set table_alias = "g" ~ fact_type[0] ~ "_" ~ chain.name -%}
        {%- set model_name = chain.model_ref ~ "_" ~ fact_type -%}
        {%- set chain_artemis_id = chain_id_map.get(chain.name | lower) -%}

        {% if chain_artemis_id is none %}
            {{ exceptions.raise_compiler_error(
                "Chain '" ~ chain.name ~ "' not found in chain_id_map. " ~
                "Add it to macros/helpers/get_artemis_chain_id_map.sql"
            ) }}
        {% endif %}

        {%- set is_new_chain = chain_artemis_id not in existing_chain_ids -%}
        {%- set is_forced_chain = chain_artemis_id in forced_chain_ids -%}

        -- {{ chain.name | upper }}: {{ model_name }}{% if is_new_chain %} (NEW CHAIN - not in target){% endif %}{% if is_forced_chain %} (FORCED){% endif %}

        select
            *,
            {#- Add observability column to track how this row was loaded -#}
            {% if not is_incremental() %}
            'FULL_REFRESH' as _dbt_load_type
            {% elif is_new_chain and is_forced_chain %}
            'NEW_CHAIN_FORCED' as _dbt_load_type
            {% elif is_new_chain %}
            'NEW_CHAIN' as _dbt_load_type
            {% elif is_forced_chain %}
            'FORCED_FULL' as _dbt_load_type
            {% else %}
            'INCREMENTAL' as _dbt_load_type
            {% endif %}
        from {{ ref(model_name) }} {{ table_alias }}
        {% if not is_incremental() %}
        where 1=1  -- Full refresh: all data
        {% else %}
            {% if is_new_chain or is_forced_chain %}
        where 1=1  -- New chain or forced: full load (all historical data)
            {% else %}
        where {{ build_chain_date_cte_filter(actual_lookback_days, [], table_alias) }}  -- Incremental: lookback window only
            {% endif %}
        {% endif %}

        {% if not loop.last %}
        UNION ALL
        {% endif %}
    {% endfor %}
{% endmacro %}
