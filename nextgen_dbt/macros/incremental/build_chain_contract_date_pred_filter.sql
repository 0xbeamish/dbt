{#
    Pred filter for token_transfers with contract_address backfill support.

    Extends the pattern from build_chain_event_date_pred_filter with an additional
    fully_backfill_contracts parameter. Contract-level backfill is token_transfers-specific
    (used for pricing re-computation when new token mappings are added).

    Uses detected_events_table (bridge temp table) for event backfill — same
    single source of truth as the CTE filter. See create_detected_events_bridge.sql.

    IMPORTANT: Uses return() to avoid recursion in config blocks.

    Usage:
        {{ config(
            incremental_predicates=[
                build_chain_contract_date_pred_filter(
                    lookback_days, fully_backfill_chains,
                    fully_backfill_contracts, only_run_chains,
                    detected_events_table='_tt_detected_events'
                )
            ]
        ) }}
#}

{% macro build_chain_contract_date_pred_filter(lookback_days, fully_backfill_chains=[], fully_backfill_contracts=[], only_run_chains=[], detected_events_table=none) %}
    {#- Defensive shape enforcement: fail loud if caller passed a bare string or mapping. -#}
    {%- set fully_backfill_chains = require_chain_list(fully_backfill_chains, 'fully_backfill_chains') -%}
    {%- set only_run_chains = require_chain_list(only_run_chains, 'only_run_chains') -%}
    {%- set fully_backfill_contracts = require_contract_list(fully_backfill_contracts, 'fully_backfill_contracts') -%}

    {%- if lookback_days is none -%}
        {%- if only_run_chains|length > 0 -%}
            {%- set only_names = [] -%}
            {%- for chain in only_run_chains -%}
                {%- do only_names.append("'" ~ chain|lower ~ "'") -%}
            {%- endfor -%}
            {%- do return("dbt_internal_dest.chain IN (" ~ (only_names|join(", ")) ~ ")") -%}
        {%- else -%}
            {%- do return("1=1") -%}
        {%- endif -%}
    {%- else -%}
        {%- set prefix = "dbt_internal_dest." -%}

        {%- set clauses = [] -%}

        {#- +1 buffer: pred filter deletes one day wider than CTE filter selects,
            ensuring the boundary day is fully replaced even with timezone skew -#}
        {%- do clauses.append(prefix ~ "block_date >= dateadd(day, -" ~ (lookback_days + 1) ~ ", sysdate()::date)") -%}

        {%- if fully_backfill_chains|length > 0 -%}
            {%- set chain_names = [] -%}
            {%- for chain in fully_backfill_chains -%}
                {%- do chain_names.append("'" ~ chain|lower ~ "'") -%}
            {%- endfor -%}
            {%- do clauses.append(prefix ~ "chain IN (" ~ (chain_names|join(", ")) ~ ")") -%}
        {%- endif -%}

        {#- Bridge table subquery for backfill events (manual + auto-detected).
            Token_transfers target has artemis_event_id but no indexed_topic_count,
            so compute md5(topic_zero || '-' || itc) at query time to match. -#}
        {%- if detected_events_table is not none -%}
            {%- do clauses.append(
                prefix ~ "artemis_event_id IN ("
                ~ "SELECT md5(topic_zero || '-' || indexed_topic_count::varchar) FROM " ~ detected_events_table ~ ")"
            ) -%}
        {%- endif -%}

        {%- if fully_backfill_contracts|length > 0 -%}
            {%- set contract_addrs = [] -%}
            {%- for addr in fully_backfill_contracts -%}
                {%- do contract_addrs.append("'" ~ addr|lower ~ "'") -%}
            {%- endfor -%}
            {%- do clauses.append(prefix ~ "contract_address IN (" ~ (contract_addrs|join(", ")) ~ ")") -%}
        {%- endif -%}

        {%- set base_pred = clauses|join(" OR ") -%}

        {%- if only_run_chains|length > 0 -%}
            {%- set only_names = [] -%}
            {%- for chain in only_run_chains -%}
                {%- do only_names.append("'" ~ chain|lower ~ "'") -%}
            {%- endfor -%}
            {%- do return("(" ~ base_pred ~ ") AND " ~ prefix ~ "chain IN (" ~ (only_names|join(", ")) ~ ")") -%}
        {%- else -%}
            {%- do return("(" ~ base_pred ~ ")") -%}
        {%- endif -%}
    {%- endif -%}
{% endmacro %}
