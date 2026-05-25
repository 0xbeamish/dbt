{#
    CTE filter for token_transfers with contract_address backfill support.

    Pure filter generator — no detection logic, no run_query() calls.
    All detection (chains and events) happens in the model's Phase 1b execute block.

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
    only_run_chains=[],
    itc_expression='indexed_topic_count',
    detected_events_table=none
) %}
    {#- Defensive shape enforcement: fail loud if caller passed a bare string or mapping. -#}
    {%- set fully_backfill_chains = require_string_list(fully_backfill_chains, 'fully_backfill_chains') -%}
    {%- set only_run_chains = require_string_list(only_run_chains, 'only_run_chains') -%}
    {%- set fully_backfill_contracts = require_string_list(fully_backfill_contracts, 'fully_backfill_contracts') -%}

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

        {%- set has_or_clauses = (fully_backfill_chains | length > 0) or (detected_events_table is not none) or (fully_backfill_contracts | length > 0) -%}
        {%- if has_or_clauses %}
    (
        {%- endif %}
    (
        {{ prefix }}{{ date_column }} >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
    )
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
        {%- if has_or_clauses %}
    )
        {%- endif %}
        {%- if only_run_chains | length > 0 %}
    AND {{ prefix }}chain IN ({{ "'" ~ (only_run_chains | map('lower') | list | join("', '")) ~ "'" }})
        {%- endif %}
    {%- endif -%}
{% endmacro %}
