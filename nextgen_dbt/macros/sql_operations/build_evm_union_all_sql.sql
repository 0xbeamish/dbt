{% macro build_evm_union_all_sql(
    fact_type,
    lookback_days=none,
    force_full_chains=[]
) %}
    {#-
        CONFIG-DRIVEN UNION ALL GENERATOR - With Direct Target Table Inspection

        Generates UNION ALL queries for unified EVM fact tables from evm_chains_config() macro.

        Queries target table ({{ this }}) directly to detect new vs existing chains:
        - New chains (not in target table): Full load (where 1=1)
        - Existing chains (in target table): Incremental load (date-based filtering)
        - Cold start (target doesn't exist): All chains use FULL LOAD (correct for first run)

        Key Features:
        ✅ Automatic new chain detection via target table query (using 'chain' column)
        ✅ No registry dependency (simpler architecture)
        ✅ No chain ID mapping needed (uses chain names directly)
        ✅ No post-hooks needed
        ✅ Works correctly on same run when chain is added
        ✅ Fast (metadata-only scan on clustered chain column)
        ✅ Gracefully handles cold start
        ✅ No seed file dependency
        ✅ Supports forced chain reprocessing
        ✅ Supports per-chain and per-fact-type enablement via 'enabled_facts' list
        ✅ Validates enabled_facts ⊆ available_facts at compile time

        Args:
            fact_type: Type of fact table ('blocks', 'events', 'traces', 'transactions')
            lookback_days: Number of days to look back (default: uses get_lookback_days())
            force_full_chains: List of chain names to force full reprocessing (default: uses var('force_full_chains'))

        Returns:
            SQL UNION ALL statements with explicit is_incremental checks for each chain

        Usage:
            unified_blocks as (
                {{ build_evm_union_all_sql('blocks') }}
            )
    -#}
    {% set evm_chains = evm_chains_config() %}
    {% set actual_lookback_days = lookback_days if lookback_days is not none else get_lookback_days() %}
    {% set actual_force_chains = force_full_chains if force_full_chains|length > 0 else var('force_full_chains', []) %}

    {% if evm_chains|length == 0 %}
        {{ exceptions.raise_compiler_error("No EVM chains configured in vars.evm_chains") }}
    {% endif %}

    {#- Validate: enabled_facts must be a subset of available_facts -#}
    {% for chain in evm_chains %}
        {%- set available = chain.get('available_facts', []) -%}
        {%- for f in chain.get('enabled_facts', []) -%}
            {%- if f not in available -%}
                {{ exceptions.raise_compiler_error("evm_chains_config: chain '" ~ chain.name ~ "' has '" ~ f ~ "' in enabled_facts but not in available_facts") }}
            {%- endif -%}
        {%- endfor -%}
    {% endfor %}

    {#- Filter chains: include only those with this fact_type in their 'enabled_facts' list -#}
    {%- set active_chains = [] -%}
    {%- set inactive_chain_names = [] -%}
    {% for chain in evm_chains %}
        {%- set chain_facts = chain.get('enabled_facts', []) -%}
        {%- if fact_type in chain_facts -%}
            {%- do active_chains.append(chain) -%}
        {%- else -%}
            {%- do inactive_chain_names.append(chain.name) -%}
        {%- endif -%}
    {% endfor %}
    {%- set active_chain_names = active_chains | map(attribute='name') | list -%}
    {% if active_chain_names|length > 0 %}
        {{ log("INFO [" ~ fact_type ~ "]: Active chains: " ~ active_chain_names|join(", "), info=true) }}
    {% endif %}
    {% if inactive_chain_names|length > 0 %}
        {{ log("INFO [" ~ fact_type ~ "]: Inactive chains (skipped): " ~ inactive_chain_names|join(", "), info=true) }}
    {% endif %}

    {#- Query TARGET TABLE directly to detect new vs existing chains -#}
    {#- SIMPLIFIED: Uses 'chain' column directly (no ID mapping needed) -#}
    {#- Queries {{ this }} (the table being built) instead of separate registry -#}
    {% set existing_chains = [] %}

    {% if is_incremental() and execute %}
        {#- Check if 'chain' column exists in target table (migration safety) -#}
        {% set target_columns = adapter.get_columns_in_relation(this) %}
        {% set column_names = target_columns | map(attribute='name') | map('lower') | list %}
        {% set has_chain_column = 'chain' in column_names %}

        {% if has_chain_column %}
            {#- Query target table for chains that already exist (using chain column) -#}
            {#- Fast: chain column can be clustered for metadata-only scan -#}
            {% set existing_chains_query %}
                select distinct chain
                from {{ this }}
                where chain is not null
            {% endset %}

            {% set existing_chain_results = run_query(existing_chains_query) %}
            {% if existing_chain_results | length > 0 %}
                {% set existing_chains = existing_chain_results.columns[0].values() %}
                {{ log("INFO: Found " ~ existing_chains|length ~ " existing chains in target table for " ~ fact_type ~ ": " ~ existing_chains|join(", "), info=true) }}
            {% else %}
                {{ log("INFO: No existing chains found in target. All chains will use FULL LOAD (cold start behavior).", info=true) }}
            {% endif %}
        {% else %}
            {#- chain column doesn't exist yet (migration case) - full reload needed -#}
            {{ log("INFO: 'chain' column not found in target table. All chains will use FULL LOAD (migration mode).", info=true) }}
        {% endif %}
    {% endif %}

    {#- Normalize forced chain names to lowercase for comparison -#}
    {% set forced_chain_names = [] %}
    {% if actual_force_chains|length > 0 %}
        {% for chain_name in actual_force_chains %}
            {% do forced_chain_names.append(chain_name | lower) %}
        {% endfor %}
    {% endif %}

    {% if active_chains|length == 0 %}
        {{ exceptions.raise_compiler_error("No chains configured with fact_type '" ~ fact_type ~ "' in evm_chains_config") }}
    {% endif %}

    {#- Log summary of new chains for visibility -#}
    {% if is_incremental() and execute %}
        {%- set new_chain_names = [] -%}
        {%- set incremental_chain_names = [] -%}
        {% for chain in active_chains %}
            {%- set chain_name_lower = chain.name | lower -%}
            {%- set is_forced = chain_name_lower in forced_chain_names -%}
            {% if chain_name_lower not in existing_chains %}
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

    {% for chain in active_chains %}
        {%- set table_alias = "g" ~ fact_type[0] ~ "_" ~ chain.name -%}
        {%- set model_name = chain.model_ref ~ "_" ~ fact_type -%}
        {%- set chain_name_lower = chain.name | lower -%}

        {%- set is_new_chain = chain_name_lower not in existing_chains -%}
        {%- set is_forced_chain = chain_name_lower in forced_chain_names -%}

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
        {% if is_new_chain or is_forced_chain %}
        where 1=1  -- New chain or forced: full load (all historical data)
        {% else %}
        where {{ build_chain_date_cte_filter(actual_lookback_days, [], table_alias) }}  -- Returns date filter or 1=1 if lookback_days is none
        {% endif %}

        {% if not loop.last %}
        UNION ALL
        {% endif %}
    {% endfor %}
{% endmacro %}
