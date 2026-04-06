{#
    CTE filter for token_transfers with contract_address backfill support.

    Extends the pattern from build_chain_event_date_cte_filter with an additional
    fully_backfill_contracts parameter. Contract-level backfill is token_transfers-specific
    (used for pricing re-computation when new token mappings are added).

    Uses detected_events_table (bridge temp table) for event backfill — same
    single source of truth as the pred filter. See create_detected_events_bridge.sql.

    Paired with build_chain_contract_date_pred_filter (target-side DELETE predicate).
    Both must include the same contract_address list for safe delete+insert.

    Usage:
        WHERE {{ build_chain_contract_date_cte_filter(
            lookback_days, fully_backfill_chains,
            fully_backfill_contracts=fully_backfill_contracts,
            detect_new_chains=true, detect_new_events=false,
            only_run_chains=only_run_chains,
            detected_events_table='_tt_detected_events'
        ) }}
#}

{% macro build_chain_contract_date_cte_filter(
    lookback_days,
    fully_backfill_chains=[],
    fully_backfill_contracts=[],
    date_column='block_date',
    table_alias=none,
    detect_new_chains=false,
    detect_new_events=false,
    only_run_chains=[],
    itc_expression='indexed_topic_count',
    detected_events_table=none
) %}
    {%- set prefix = table_alias ~ "." if table_alias else "" -%}

    {%- if this is defined -%}
        {%- set in_incremental_mode = is_incremental() -%}
    {%- else -%}
        {%- set in_incremental_mode = lookback_days is not none -%}
    {%- endif -%}

    {%- if not in_incremental_mode or lookback_days is none -%}
    {%- if only_run_chains | length > 0 -%}
    {{ prefix }}chain IN ({{ "'" ~ (only_run_chains | map('lower') | list | join("', '")) ~ "'" }})
    {%- else -%}
    1=1
    {%- endif -%}
    {%- else -%}

        {%- set detected_chains = [] -%}
        {%- set detected_topic_0s = [] -%}

        {%- if needs_model_build() and (detect_new_chains or detect_new_events) -%}

            {%- if detect_new_chains -%}
                {%- set detected_chain_labels = [] -%}
                {%- set existing_chains_query -%}
                    SELECT DISTINCT chain FROM {{ this }}
                {%- endset -%}
                {%- set existing_chains = run_query(existing_chains_query).columns[0].values() -%}

                {%- set source_chains_query -%}
                    SELECT DISTINCT chain, artemis_chain_id FROM {{ ref('fact_evm_decoded_events') }}
                    WHERE block_date >= DATEADD(day, -{{ lookback_days }}, SYSDATE()::date)
                    {%- if only_run_chains | length > 0 %}
                    AND chain IN ({{ "'" ~ (only_run_chains | map('lower') | list | join("', '")) ~ "'" }})
                    {%- endif %}
                {%- endset -%}
                {%- set source_results = run_query(source_chains_query) -%}

                {%- for i in range(source_results.columns[0].values() | length) -%}
                    {%- set chain_name = source_results.columns[0].values()[i] -%}
                    {%- set chain_id = source_results.columns[1].values()[i] -%}
                    {%- if chain_name not in existing_chains -%}
                        {%- do detected_chains.append(chain_name) -%}
                        {%- do detected_chain_labels.append(chain_name ~ " (" ~ chain_id ~ ")") -%}
                    {%- endif -%}
                {%- endfor -%}
            {%- endif -%}

            {{ log("", info=true) }}
            {{ log("============================================================", info=true) }}
            {{ log("TOKEN TRANSFERS CTE FILTER: Compile-Time Detection", info=true) }}
            {{ log("============================================================", info=true) }}
            {%- if only_run_chains | length > 0 -%}
                {{ log("  ONLY RUN CHAINS: " ~ only_run_chains | join(", "), info=true) }}
            {%- endif -%}
            {%- if detect_new_chains -%}
                {%- if detected_chains | length > 0 -%}
                    {{ log("  NEW CHAINS (target inspection): " ~ detected_chain_labels | join(", "), info=true) }}
                {%- else -%}
                    {{ log("  New chains: None detected", info=true) }}
                {%- endif -%}
            {%- endif -%}
            {%- if fully_backfill_chains | length > 0 -%}
                {{ log("  BACKFILL CHAINS: " ~ fully_backfill_chains | join(", "), info=true) }}
            {%- endif -%}
            {%- if detected_events_table is not none -%}
                {{ log("  BACKFILL EVENTS: via bridge table " ~ detected_events_table, info=true) }}
            {%- endif -%}
            {%- if fully_backfill_contracts | length > 0 -%}
                {{ log("  BACKFILL CONTRACTS: " ~ fully_backfill_contracts | length ~ " contract_addresses", info=true) }}
            {%- endif -%}
            {{ log("============================================================", info=true) }}
            {{ log("", info=true) }}
        {%- endif -%}

        {%- set has_or_clauses = (detected_chains | length > 0) or (detected_topic_0s | length > 0) or (fully_backfill_chains | length > 0) or (detected_events_table is not none) or (fully_backfill_contracts | length > 0) -%}
        {%- if only_run_chains | length > 0 and has_or_clauses %}
    (
        {%- endif %}
    (
        {{ prefix }}{{ date_column }} >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
    )
        {%- if detected_chains | length > 0 %}
    OR {{ prefix }}chain IN ({{ "'" ~ (detected_chains | join("', '")) ~ "'" }})
        {%- endif %}
        {%- if detected_topic_0s | length > 0 %}
    OR {{ format_event_identifier_filter(detected_topic_0s, prefix ~ 'topic_0', prefix ~ itc_expression) }}
        {%- endif %}
        {%- if fully_backfill_chains | length > 0 %}
    OR {{ prefix }}chain IN ({{ "'" ~ (fully_backfill_chains | map('lower') | list | join("', '")) ~ "'" }})
        {%- endif %}
        {%- if detected_events_table is not none %}
    OR ({{ prefix }}topic_0, {{ prefix }}{{ itc_expression }}) IN (
        SELECT topic_zero, indexed_topic_count FROM {{ detected_events_table }}
    )
        {%- endif %}
        {%- if fully_backfill_contracts | length > 0 %}
    OR {{ prefix }}contract_address IN ({{ "'" ~ (fully_backfill_contracts | map('lower') | list | join("', '")) ~ "'" }})
        {%- endif %}
        {%- if only_run_chains | length > 0 and has_or_clauses %}
    )
        {%- endif %}
        {%- if only_run_chains | length > 0 %}
    AND {{ prefix }}chain IN ({{ "'" ~ (only_run_chains | map('lower') | list | join("', '")) ~ "'" }})
        {%- endif %}
    {%- endif -%}
{% endmacro %}
