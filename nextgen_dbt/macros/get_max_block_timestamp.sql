{#
    Returns the MAX of a column (default block_timestamp) on `table_name` as
    a literal string at PARSE TIME, suitable for embedding into a WHERE clause
    via Jinja substitution. Equivalent in shape to bigquery_us/macros/helpers.sql
    get_max_timestamp; lives here as a separate macro because nextgen_dbt is
    a separate dbt project (macros are not cross-project).

    Why parse-time literal substitution beats embedded subquery:
        Correlated subquery in WHERE — `(select max(col) from {{ this }})` —
        is opaque to the Snowflake optimizer; it can't push the predicate
        through to partition / micro-partition pruning. Result: every
        incremental run does a full table scan to stage the lookback window.
        Literal substitution emits a concrete value at parse time;
        Snowflake's pruner can use it.

    Usage:
        {% set max_ts = get_max_block_timestamp(this) %}
        ...
        {% if is_incremental() and max_ts is not none %}
        where block_timestamp >= dateadd('day', -3, '{{ max_ts }}'::timestamp_ntz)
        {% endif %}

    Reviewer flag PR #4591 finding #2.
#}

{% macro get_max_block_timestamp(table_name, column='block_timestamp') %}
    {% if execute and is_incremental() %}
        {%- set q -%}
            select max({{ column }}) from {{ table_name }}
        {%- endset -%}
        {%- set r = run_query(q) -%}
        {%- if r and r.columns[0].values()|length > 0 -%}
            {{ return(r.columns[0].values()[0]) }}
        {%- else -%}
            {{ return(none) }}
        {%- endif -%}
    {% else %}
        {{ return(none) }}
    {% endif %}
{% endmacro %}
