{#
    Pred filter for token_transfers with contract_address backfill support.

    Extends the pattern from build_chain_event_date_pred_filter with an additional
    fully_backfill_contracts parameter. Contract-level backfill is token_transfers-specific
    (used for pricing re-computation when new token mappings are added).

    Paired with build_chain_contract_date_cte_filter (source-side CTE filter).
    Both must include the same contract_address list for safe delete+insert.

    IMPORTANT: Uses return() to avoid recursion in config blocks.

    Usage:
        {{ config(
            incremental_predicates=[
                build_chain_contract_date_pred_filter(
                    lookback_days, fully_backfill_chains, all_backfill_events,
                    fully_backfill_contracts, only_run_chains
                )
            ]
        ) }}
#}

{% macro build_chain_contract_date_pred_filter(lookback_days, fully_backfill_chains=[], fully_backfill_events=[], fully_backfill_contracts=[], only_run_chains=[]) %}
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

        {#- artemis_event_id mode: token_transfers target has artemis_event_id but no indexed_topic_count column,
            so we compute md5(topic_zero || '-' || itc) at query time to match the stored surrogate key -#}
        {%- if fully_backfill_events|length > 0 -%}
            {%- do clauses.append(format_event_identifier_filter(fully_backfill_events, prefix ~ 'topic_0', artemis_event_id_column=prefix ~ 'artemis_event_id')) -%}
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
