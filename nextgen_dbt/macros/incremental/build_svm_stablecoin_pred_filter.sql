{% macro build_svm_stablecoin_pred_filter(lookback_days, date_column, bridge_table) %}
    {#-
        SVM stablecoin pred filter: combines date-based predicate with bridge
        table subquery for detected stablecoin contracts.

        Returns a single predicate string that:
        1. Matches rows in the lookback window (via build_date_pred_filter)
        2. OR matches rows whose contract_address is in the detection bridge table

        IMPORTANT: Uses return() instead of printing output to avoid recursion
        in config blocks. Config evaluation re-renders printed output multiple times.
        Same pattern as build_chain_event_date_pred_filter.

        Args:
            lookback_days: Number of days to look back (will add +1 buffer), or none for all data
            date_column: Name of the date column to filter on (e.g., 'block_date')
            bridge_table: Name of the session temp table with detected contracts (e.g., '_sc_tt_detected_contracts')

        Returns:
            SQL predicate string combining date filter OR bridge subquery
            Or 1=1 when lookback_days is none

        Usage:
            {{ config(
                incremental_predicates=[
                    build_svm_stablecoin_pred_filter(lookback_days, 'block_date', '_sc_tt_detected_contracts')
                ]
            ) }}
    -#}
    {%- if lookback_days is none -%}
        {%- do return("1=1") -%}
    {%- else -%}
        {%- do return(
            "(" ~ build_date_pred_filter(lookback_days, date_column)
            ~ " OR lower(dbt_internal_dest.contract_address) IN (SELECT contract_address FROM " ~ bridge_table ~ "))"
        ) -%}
    {%- endif -%}
{% endmacro %}
