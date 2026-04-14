{#
    Pred filter for SVM stablecoin models with mint-address backfill support.

    Extends the date-only build_date_pred_filter pattern with an additional
    OR clause for detected stablecoin mints that need historical backfill.

    Uses detected_mints_table (bridge temp table) for mint backfill — same
    single source of truth as the CTE filter. See create_stablecoin_detection_bridge.sql.

    IMPORTANT: Uses return() to avoid recursion in config blocks.

    Usage:
        {{ config(
            incremental_predicates=[
                build_stablecoin_pred_filter(
                    lookback_days,
                    date_column='block_date',
                    detected_mints_table='_sc_detected_mints'
                )
            ]
        ) }}
#}

{% macro build_stablecoin_pred_filter(lookback_days=3, date_column='block_date', detected_mints_table=none) %}
    {%- if lookback_days is none -%}
        {%- do return("1=1") -%}
    {%- else -%}
        {%- set prefix = "dbt_internal_dest." -%}

        {%- set clauses = [] -%}

        {%- do clauses.append(prefix ~ date_column ~ " >= dateadd(day, -" ~ (lookback_days + 1) ~ ", sysdate()::date)") -%}

        {%- if detected_mints_table is not none -%}
            {%- do clauses.append(
                prefix ~ "contract_address IN ("
                ~ "SELECT mint_address FROM " ~ detected_mints_table ~ ")"
            ) -%}
        {%- endif -%}

        {%- set base_pred = clauses | join(" OR ") -%}
        {%- do return("(" ~ base_pred ~ ")") -%}
    {%- endif -%}
{% endmacro %}
