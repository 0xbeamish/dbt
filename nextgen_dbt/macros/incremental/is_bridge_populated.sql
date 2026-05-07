{% macro is_bridge_populated(bridge_table_name) %}
    {#-
        Probe a session-scoped detection bridge table; returns true if populated
        OR if the count probe fails. Used by run_*_detection consumers to gate a
        source-CTE OR-clause for partition pruning (PR #4308 / #4370).

        Asymmetry rationale (closes #4363): DELETE-side incremental_predicates is
        parse-time-locked and includes the bridge subquery unconditionally, so on
        detection-day DELETE reaches historical rows for newly-detected contracts.
        If the source-CTE OR-clause is dropped due to a transient probe failure,
        INSERT misses those same rows → silent data loss. Fail-safe to true on
        probe failure trades scan cost for correctness; only confirmed COUNT(*)==0
        drops the OR.

        Args: bridge_table_name (string) — e.g. '_sc_detected_contracts'.
        Returns: boolean.
    -#}

    {%- if not execute -%}
        {%- do return(false) -%}
    {%- endif -%}

    {%- set count_query -%}
        SELECT COUNT(*) AS n FROM {{ bridge_table_name }}
    {%- endset -%}

    {%- set count_result = run_query(count_query) -%}

    {#- Confirmed-empty branch: probe succeeded AND value is 0 → drop the OR-clause. -#}
    {%- if count_result and (count_result.columns[0].values()[0] | int) == 0 -%}
        {%- do return(false) -%}
    {%- endif -%}

    {#- All other branches (probe succeeded with value > 0; probe returned None /
        unexpected shape): preserve the OR-clause. Fail-safe to correctness. -#}
    {%- do return(true) -%}

{% endmacro %}
