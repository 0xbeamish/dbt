{% macro build_chain_event_date_cte_filter(
    lookback_days,
    force_full_chains=[],
    force_full_events=[],
    table_alias=none,
    existing_chain_col=none,
    existing_event_col=none,
    forced_chain_col=none
) %}
    {#-
        Builds WHERE clause filter for CTEs with date-based incremental logic.
        Supports two modes:

        MODE 1 - Simple (compile-time): When JOIN columns NOT provided
          - Standard lookback window filtering
          - Forced chain/event overrides
          - Used by: downstream_hashes CTE, other simple queries

        MODE 2 - Runtime Filter Adaptation: When JOIN columns ARE provided
          - Filters adapt based on JOIN results at runtime
          - Automatic full loads for new chains and new event types
          - Used by: events CTE in fact_evm_decoded_events

        CRITICAL for Mode 2: Query must have LEFT JOINs to:
          - existing_chains (provides existing_chain_col)
          - existing_event_signatures (provides existing_event_col)
          - forced_chains (provides forced_chain_col)

        Runtime Filtering Logic (Mode 2):
          - NEW_CHAIN (chain not in registry): Full historical load
          - NEW_EVENT (chain exists, event doesn't): Full historical load for that event
          - FORCED_CHAIN (explicit override): Full historical load
          - FORCED_EVENT (explicit override): Full historical load
          - EXISTING (chain + event in registry): Incremental window (lookback_days)

        When lookback_days is none (from get_lookback_days() on --full-refresh),
        returns 1=1 to load all data.

        Args:
            lookback_days: Number of days to look back (exact, no buffer added), or none for all data
            force_full_chains: List of chain names to force full reprocessing (e.g., ["ethereum"])
            force_full_events: List of topic_0 hashes to force full reprocessing
            table_alias: Optional table alias prefix (e.g., "e" → "e.block_date")
            existing_chain_col: Column reference for existing chains JOIN (enables runtime mode)
            existing_event_col: Column reference for existing events JOIN (enables runtime mode)
            forced_chain_col: Column reference for forced chains JOIN (enables runtime mode)

        Returns:
            SQL WHERE clause conditions (without "WHERE" keyword)

        Usage (Mode 1 - Simple):
            where {{ build_chain_event_date_cte_filter(lookback_days, force_full_chains, force_full_events) }}

        Usage (Mode 2 - Runtime):
            from {{ ref("fact_evm_events") }} e
            left join existing_chains ec on e.artemis_chain_id = ec.artemis_chain_id
            left join existing_event_signatures ees on ...
            left join forced_chains fc on e.chain = fc.chain
            where {{ build_chain_event_date_cte_filter(
                lookback_days,
                force_full_chains,
                force_full_events,
                table_alias='e',
                existing_chain_col='ec.artemis_chain_id',
                existing_event_col='ees.topic_0',
                forced_chain_col='fc.chain'
            ) }}

        Example Output (Mode 1, lookback_days=3, no forced):
            block_date >= dateadd(day, -3, sysdate()::date)

        Example Output (Mode 2, incremental):
            (
                ec.artemis_chain_id is not null
                and ees.topic_0 is not null
                and fc.chain is null
                and e.block_date >= dateadd(day, -3, sysdate()::date)
            )
            or ec.artemis_chain_id is null
            or (ec.artemis_chain_id is not null and ees.topic_0 is null)
            or fc.chain is not null

        Example Output (--full-refresh):
            1=1
    -#}
    {%- set prefix = table_alias ~ "." if table_alias else "" -%}
    {%- set runtime_mode = existing_chain_col is not none and existing_event_col is not none and forced_chain_col is not none -%}

    {#- Determine if we're in incremental mode, handling run-operation context where 'this' is undefined -#}
    {#- When 'this' is undefined (run-operation/testing), treat as incremental if lookback_days is provided -#}
    {%- if this is defined -%}
        {%- set in_incremental_mode = is_incremental() -%}
    {%- else -%}
        {#- run-operation context: simulate incremental mode for testing (when lookback_days is set) -#}
        {%- set in_incremental_mode = lookback_days is not none -%}
    {%- endif -%}

    {#- LOGGING: Runtime mode detection logging (only during model compilation, not run-operation) -#}
    {%- if runtime_mode and execute and this is defined and in_incremental_mode -%}
        {%- set _ = _log_chain_event_detection(lookback_days, force_full_chains, force_full_events) -%}
    {%- endif -%}

    {%- if not in_incremental_mode or lookback_days is none -%}
    {#- Full refresh or no lookback: Load everything -#}
    1=1
    {%- elif runtime_mode -%}
    {#- MODE 2: Runtime Filter Adaptation based on JOIN results -#}
    (
        {#- EXISTING chains + EXISTING events: Apply lookback filter -#}
        {{ existing_chain_col }} is not null
        and {{ existing_event_col }} is not null
        and {{ forced_chain_col }} is null
        {% if force_full_events|length > 0 %}
        and {{ prefix }}topic_0 not in ({{ get_forced_event_topics_sql(force_full_events) }})
        {% endif %}
        and {{ prefix }}block_date >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
    )
    {# NEW_CHAIN: Full historical load #}
    or {{ existing_chain_col }} is null
    {# NEW_EVENT: Full historical load for this event type #}
    or ({{ existing_chain_col }} is not null and {{ existing_event_col }} is null)
    {# FORCED_CHAIN: Full historical load #}
    or {{ forced_chain_col }} is not null
    {% if force_full_events|length > 0 %}
    {# FORCED_EVENT: Full historical load #}
    or {{ prefix }}topic_0 in ({{ get_forced_event_topics_sql(force_full_events) }})
    {% endif %}
    {%- else -%}
    {#- MODE 1: Simple date-based filter (compile-time) -#}
    {{ prefix }}block_date >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
    {% if force_full_chains|length > 0 %}
    OR {{ prefix }}chain IN ({{ "'" ~ (force_full_chains | map('lower') | list | join("', '")) ~ "'" }})
    {% endif %}
    {% if force_full_events|length > 0 %}
    OR {{ prefix }}topic_0 IN ({{ get_forced_event_topics_sql(force_full_events) }})
    {% endif %}
    {%- endif -%}
{% endmacro %}


{% macro _log_chain_event_detection(lookback_days, force_full_chains, force_full_events) %}
    {#-
        Internal helper macro for logging chain/event detection status.
        Queries the registry and source to detect new chains/events at compile time.
        Only called during execute phase in runtime mode.
    -#}

    {#- Query registry for known chains (artemis_chain_id only) -#}
    {% set registry_chains_query %}
        select distinct artemis_chain_id
        from {{ ref('int_evm_chain_event_registry') }}
    {% endset %}

    {% set registry_chains_result = run_query(registry_chains_query) %}
    {% set registry_chain_ids = registry_chains_result.columns[0].values() if registry_chains_result|length > 0 else [] %}

    {#- Query source for chains in lookback window with human-readable names -#}
    {% set source_chains_query %}
        select distinct artemis_chain_id, chain
        from {{ ref('fact_evm_events') }}
        where block_date >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
    {% endset %}

    {% set source_chains_result = run_query(source_chains_query) %}

    {#- Detect new chains (in source but not in registry) -#}
    {% set new_chains = [] %}
    {% set incremental_chains = [] %}
    {% if source_chains_result|length > 0 %}
        {% for row in source_chains_result.rows %}
            {% set chain_id = row[0] %}
            {% set chain_name = row[1] %}
            {% if chain_id not in registry_chain_ids %}
                {% do new_chains.append(chain_name) %}
            {% else %}
                {% do incremental_chains.append(chain_name) %}
            {% endif %}
        {% endfor %}
    {% endif %}

    {#- Query for new event signatures (events in source lookback window not in registry) -#}
    {% set new_events_query %}
        select count(distinct concat(e.artemis_chain_id, '|', e.topic_0, '|', array_size(e.topics) - 1)) as new_event_count
        from {{ ref('fact_evm_events') }} e
        left join {{ ref('int_evm_chain_event_registry') }} r
            on e.artemis_chain_id = r.artemis_chain_id
            and e.topic_0 = r.topic_0
            and array_size(e.topics) - 1 = r.indexed_topic_count
        where e.block_date >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
        and r.topic_0 is null
    {% endset %}

    {% set new_events_result = run_query(new_events_query) %}
    {% set new_event_count = new_events_result.columns[0].values()[0] if new_events_result|length > 0 else 0 %}

    {#- Log detection results -#}
    {{ log("", info=true) }}
    {{ log("============================================================", info=true) }}
    {{ log("DECODED EVENTS: Chain & Event Detection", info=true) }}
    {{ log("============================================================", info=true) }}

    {#- Log new chains -#}
    {% if new_chains|length > 0 %}
        {{ log("  NEW CHAINS DETECTED (will get FULL historical load):", info=true) }}
        {% for chain in new_chains %}
            {{ log("    - " ~ chain, info=true) }}
        {% endfor %}
    {% else %}
        {{ log("  New chains: None detected", info=true) }}
    {% endif %}

    {#- Log new events -#}
    {% if new_event_count > 0 %}
        {{ log("  NEW EVENT SIGNATURES: " ~ new_event_count ~ " detected (will get FULL historical load)", info=true) }}
    {% else %}
        {{ log("  New event signatures: None detected", info=true) }}
    {% endif %}

    {{ log("------------------------------------------------------------", info=true) }}

    {#- Log incremental chains -#}
    {{ log("  INCREMENTAL CHAINS (lookback=" ~ lookback_days ~ " days):", info=true) }}
    {% if incremental_chains|length > 0 %}
        {{ log("    " ~ incremental_chains|join(", "), info=true) }}
    {% else %}
        {{ log("    (none - all chains are new)", info=true) }}
    {% endif %}

    {#- Log forced overrides if any -#}
    {% if force_full_chains|length > 0 or force_full_events|length > 0 %}
        {{ log("------------------------------------------------------------", info=true) }}
        {{ log("  FORCED OVERRIDES:", info=true) }}
        {% if force_full_chains|length > 0 %}
            {{ log("    Forced chains: " ~ force_full_chains|join(", "), info=true) }}
        {% endif %}
        {% if force_full_events|length > 0 %}
            {{ log("    Forced events: " ~ force_full_events|length ~ " topic_0 hashes", info=true) }}
        {% endif %}
    {% endif %}

    {{ log("============================================================", info=true) }}
    {{ log("", info=true) }}
{% endmacro %}
