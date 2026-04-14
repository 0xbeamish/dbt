{#
    CTE filter for SVM stablecoin models with mint-address backfill support.

    Pure filter generator — no detection logic, no run_query() calls.
    All detection happens in the model's execute block.

    Extends the date-only build_date_cte_filter pattern with an additional
    OR clause for detected stablecoin mints that need historical backfill.

    Uses detected_mints_table (bridge temp table) for mint backfill — same
    single source of truth as the pred filter. See create_stablecoin_detection_bridge.sql.

    Paired with build_stablecoin_pred_filter (target-side DELETE predicate).

    Usage:
        WHERE {{ build_stablecoin_cte_filter(
            lookback_days=lookback_days,
            date_column='t.block_timestamp',
            contract_column='t.contract_address',
            detected_mints_table='_sc_detected_mints'
        ) }}
#}

{% macro build_stablecoin_cte_filter(
    lookback_days=3,
    date_column='block_date',
    contract_column='contract_address',
    detected_mints_table=none
) %}
    {%- if this is defined -%}
        {%- set in_incremental_mode = is_incremental() -%}
    {%- else -%}
        {%- set in_incremental_mode = lookback_days is not none -%}
    {%- endif -%}

    {%- if not in_incremental_mode or lookback_days is none -%}
    1=1
    {%- else -%}
    (
        {{ date_column }} >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
        {%- if detected_mints_table is not none %}
        OR {{ contract_column }} IN (
            SELECT mint_address FROM {{ detected_mints_table }}
        )
        {%- endif %}
    )
    {%- endif -%}
{% endmacro %}
