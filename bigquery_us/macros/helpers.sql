{% macro get_max_timestamp(table_name, timestamp_column, partition_filter_lookback_days=none) %}
    {#-
        Opt-in partition_filter_lookback_days: when set, scopes the MAX() query
        to the last N days. Required for tables with `require_partition_filter=true`
        (BQ rejects unfiltered scans of those tables). Default None preserves
        existing behavior for the 40+ pre-existing callers.

        IMPORTANT: when partition_filter_lookback_days is set, `timestamp_column`
        MUST be a DATE-typed partition column. The filter expands to
        `DATE_SUB(CURRENT_DATE(), INTERVAL N DAY)` and BQ will reject the
        comparison against a TIMESTAMP partition (type mismatch / no pruning).
        Stellar Bronze callers pass `closed_at_date` (DATE) — correct. Future
        TIMESTAMP-partitioned callers should add a TIMESTAMP_SUB branch here.
    -#}
    {% if is_incremental() %}
        {%- set max_timestamp_query -%}
        SELECT MAX({{ timestamp_column }}) as max_timestamp
        FROM {{ table_name }}
        {%- if partition_filter_lookback_days is not none %}
        WHERE {{ timestamp_column }} >= DATE_SUB(CURRENT_DATE(), INTERVAL {{ partition_filter_lookback_days }} DAY)
        {%- endif %}
        {%- endset -%}

        {%- set max_timestamp_results = run_query(max_timestamp_query) -%}

        {%- if execute -%}
            {% set max_timestamp = max_timestamp_results.columns[0].values()[0] %}
            {#- Fail-loud on null max during incremental: if a partitioned-target table
                has been paused longer than `partition_filter_lookback_days`, MAX returns
                NULL → caller's `if max_anchor and is_incremental()` falls to the bootstrap
                branch → silent partition hole in the gap. Raise instead so the outage is
                visible. Skip when `partition_filter_lookback_days` is unset (legacy
                callers that scan the full table can legitimately get NULL on an empty
                target — that's not an outage signal). Reviewer flag PR #4498 A1. -#}
            {%- if max_timestamp is none and partition_filter_lookback_days is not none -%}
                {%- do exceptions.raise_compiler_error(
                    "get_max_timestamp: incremental run found NULL max(" ~ timestamp_column ~ ") "
                    ~ "on " ~ table_name ~ " within last " ~ partition_filter_lookback_days
                    ~ " days. Likely cause: target table paused beyond the lookback window. "
                    ~ "Resolution: widen partition_filter_lookback_days on the caller, "
                    ~ "or run with --full-refresh + --vars '{\"bootstrap_days\": <wide>}' "
                    ~ "to recover. Falling through to bootstrap would leave a partition hole."
                ) -%}
            {%- endif -%}
        {% else %} {% set max_timestamp = none %}
        {%- endif -%}

        {{ return(max_timestamp) }}
    {% else %} {{ return(none) }}
    {% endif %}
{% endmacro %}

{% macro export_iceberg_metadata() %}
    EXPORT TABLE METADATA FROM {{ this }}
{% endmacro %}
