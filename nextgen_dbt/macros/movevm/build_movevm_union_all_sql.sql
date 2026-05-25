{% macro build_movevm_union_all_sql(
    fact_type,
    lookback_days=none,
    fully_backfill_chains=[],
    only_run_chains=[]
) %}
    {#-
        CONFIG-DRIVEN UNION ALL GENERATOR FOR MOVEVM CHAINS

        Mirrors build_cosmos_union_all_sql structurally. Uses movevm_chains_config().
        See build_cosmos_union_all_sql.sql for full documentation.

        Args:
            fact_type: Type of fact table ('blocks', 'events', 'transactions', 'transfer_legs')
            lookback_days: Number of days to look back (default: uses get_lookback_days())
            fully_backfill_chains: List of chain names to force full reprocessing
            only_run_chains: When non-empty, ONLY listed chains are included

        Usage:
            unified_blocks as (
                {{ build_movevm_union_all_sql('blocks') }}
            )
    -#}
    {% set movevm_chains = movevm_chains_config() %}
    {% set actual_lookback_days = lookback_days if lookback_days is not none else get_lookback_days() %}
    {#- Defensive shape enforcement: fail loud on bare-string / mapping inputs at both the
        parameter and the var fallback before the |map('lower') iteration. -#}
    {% set fully_backfill_chains = require_string_list(fully_backfill_chains, 'fully_backfill_chains') %}
    {% set only_run_chains = require_string_list(only_run_chains, 'only_run_chains') %}
    {#- Second require_string_list normalizes the var() fallback path when parameter was passed empty — same shape contract, different source. -#}
    {% set backfill_chains_raw = fully_backfill_chains if fully_backfill_chains|length > 0 else require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
    {% set only_chains_raw = only_run_chains if only_run_chains|length > 0 else require_string_list(var('only_run_chains', []), 'only_run_chains') %}
    {% set backfill_chains = backfill_chains_raw | map('lower') | list %}
    {% set only_chains = only_chains_raw | map('lower') | list %}

    {% if movevm_chains|length == 0 %}
        {{ exceptions.raise_compiler_error("No MoveVM chains configured in movevm_chains_config()") }}
    {% endif %}

    {#- Validate: enabled_facts must be a subset of available_facts -#}
    {% for chain in movevm_chains %}
        {%- set available = chain.get('available_facts', []) -%}
        {%- for f in chain.get('enabled_facts', []) -%}
            {%- if f not in available -%}
                {{ exceptions.raise_compiler_error("movevm_chains_config: chain '" ~ chain.name ~ "' has '" ~ f ~ "' in enabled_facts but not in available_facts") }}
            {%- endif -%}
        {%- endfor -%}
    {% endfor %}

    {#- Filter chains: include only those with this fact_type in their 'enabled_facts' list -#}
    {%- set active_chains = [] -%}
    {%- set inactive_chain_names = [] -%}
    {% for chain in movevm_chains %}
        {%- set chain_facts = chain.get('enabled_facts', []) -%}
        {%- if fact_type in chain_facts -%}
            {%- do active_chains.append(chain) -%}
        {%- else -%}
            {%- do inactive_chain_names.append(chain.name) -%}
        {%- endif -%}
    {% endfor %}

    {#- Apply only_run_chains filter: when set, restrict to ONLY listed chains -#}
    {% if only_chains|length > 0 %}
        {%- set excluded_by_only_run = [] -%}
        {%- set unknown_only_run = [] -%}
        {%- set filtered_active_chains = [] -%}
        {%- set active_lower_names = active_chains | map(attribute='name') | map('lower') | list -%}
        {% for chain in active_chains %}
            {%- if chain.name | lower in only_chains -%}
                {%- do filtered_active_chains.append(chain) -%}
            {%- else -%}
                {%- do excluded_by_only_run.append(chain.name) -%}
            {%- endif -%}
        {% endfor %}
        {% for name in only_chains %}
            {%- if name not in active_lower_names -%}
                {%- do unknown_only_run.append(name) -%}
            {%- endif -%}
        {% endfor %}
        {%- set active_chains = filtered_active_chains -%}
    {% endif %}

    {#- Query TARGET TABLE directly to detect new vs existing chains -#}
    {% set existing_chains = [] %}

    {% if is_incremental() and execute %}
        {% set target_columns = adapter.get_columns_in_relation(this) %}
        {% set column_names = target_columns | map(attribute='name') | map('lower') | list %}
        {% set has_chain_column = 'chain' in column_names %}

        {% if has_chain_column %}
            {% set existing_chains_query %}
                select distinct chain
                from {{ this }}
                where chain is not null
            {% endset %}

            {% set existing_chain_results = run_query(existing_chains_query) %}
            {% if existing_chain_results | length > 0 %}
                {% set existing_chains = existing_chain_results.columns[0].values() %}
            {% endif %}
        {% endif %}
    {% endif %}

    {% if active_chains|length == 0 %}
        {%- if only_chains|length > 0 -%}
            {% if execute %}{{ log("INFO [movevm/" ~ fact_type ~ "]: No active chains — skipping with no-op query.", info=true) }}{% endif %}
            {{ return("SELECT * FROM " ~ this ~ " WHERE 1=0") }}
        {%- else -%}
            {{ exceptions.raise_compiler_error("No MoveVM chains configured with fact_type '" ~ fact_type ~ "' in movevm_chains_config") }}
        {%- endif -%}
    {% endif %}

    {#- Log compact summary -#}
    {% if is_incremental() and execute %}
        {%- set new_chains_list = [] -%}
        {%- set inc_chains_list = [] -%}
        {%- set backfill_list = [] -%}
        {% for chain in active_chains %}
            {%- set chain_name_lower = chain.name | lower -%}
            {%- set is_backfill = chain_name_lower in backfill_chains -%}
            {% if chain_name_lower not in existing_chains %}
                {%- do new_chains_list.append(chain.name) -%}
            {% else %}
                {%- do inc_chains_list.append(chain.name) -%}
            {% endif %}
            {%- if is_backfill -%}
                {%- do backfill_list.append(chain.name) -%}
            {%- endif -%}
        {% endfor %}
        {%- set total = active_chains|length -%}
        {%- set n_new = new_chains_list|length -%}
        {%- set n_inc = inc_chains_list|length -%}
        {%- set parts = [] -%}
        {%- if n_new > 0 -%}
            {%- if n_new == total and total > 5 -%}
                {%- do parts.append(n_new ~ " new (cold start)") -%}
            {%- else -%}
                {%- do parts.append(n_new ~ " new (" ~ new_chains_list|join(", ") ~ ")") -%}
            {%- endif -%}
        {%- else -%}
            {%- do parts.append("0 new") -%}
        {%- endif -%}
        {%- if n_inc > 0 -%}
            {%- do parts.append(n_inc ~ " incremental") -%}
        {%- else -%}
            {%- do parts.append("0 incremental") -%}
        {%- endif -%}
        {%- set backfill_suffix = "" -%}
        {%- if backfill_list|length > 0 -%}
            {%- set backfill_suffix = " (backfill: " ~ backfill_list|join(", ") ~ ")" -%}
        {%- endif -%}
        {{ log("INFO [movevm/" ~ fact_type ~ "]: " ~ total ~ " chains — " ~ parts|join(", ") ~ backfill_suffix, info=true) }}
    {% endif %}

    {% for chain in active_chains %}
        {%- set table_alias = "g" ~ fact_type[0] ~ "_" ~ chain.name -%}
        {%- set model_name = chain.model_ref ~ "_" ~ fact_type -%}
        {%- set chain_name_lower = chain.name | lower -%}

        {%- set is_new_chain = chain_name_lower not in existing_chains -%}
        {%- set is_backfill_chain = chain_name_lower in backfill_chains -%}

        -- {{ chain.name | upper }}: {{ model_name }}{% if is_new_chain %} (NEW CHAIN - not in target){% endif %}{% if is_backfill_chain %} (BACKFILL){% endif %}

        select
            *,
            {% if not is_incremental() %}
            'FULL_REFRESH' as _dbt_load_type
            {% elif is_new_chain and is_backfill_chain %}
            'NEW_CHAIN_BACKFILL' as _dbt_load_type
            {% elif is_new_chain %}
            'NEW_CHAIN' as _dbt_load_type
            {% elif is_backfill_chain %}
            'BACKFILL' as _dbt_load_type
            {% else %}
            'INCREMENTAL' as _dbt_load_type
            {% endif %}
        from {{ ref(model_name) }} {{ table_alias }}
        {% if is_new_chain or is_backfill_chain %}
        where 1=1
        {% else %}
        where {{ build_chain_date_cte_filter(actual_lookback_days, [], table_alias) }}
        {% endif %}

        {% if not loop.last %}
        UNION ALL
        {% endif %}
    {% endfor %}
{% endmacro %}
