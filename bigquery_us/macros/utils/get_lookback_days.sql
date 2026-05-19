{% macro get_lookback_days(default_days=3, test_mode_days=1) %}
    {#-
        Returns the effective lookback_days for incremental filtering.

        Single source of truth for date-based incremental windows in the
        bigquery_us project. Mirrors nextgen_dbt/macros/utils/get_lookback_days.sql.

        Priority:
        1. Explicit var('lookback_days') - always wins
        2. test_mode=true - uses test_mode_days default (for dev runs)
        3. --full-refresh (no explicit vars) - returns none (all data)
        4. Otherwise - uses default_days (production default)

        Args:
            default_days: Production default lookback (default: 3)
            test_mode_days: Dev/test mode default lookback (default: 1)

        Returns:
            Integer number of days to look back, or none for "all data"

        Usage (AK literal-anchored partition-pruning pattern, per
        bigquery_us/macros/helpers.sql:1 get_max_timestamp):

            {% set lookback_days = get_lookback_days() %}
            {% set bootstrap_days = var('bootstrap_days', 7) %}
            {% set max_anchor = get_max_timestamp(this, 'closed_at_date') %}

            {{ config(
                materialized='incremental',
                incremental_strategy='insert_overwrite',
                partition_by={'field': 'closed_at_date', 'data_type': 'date'},
                require_partition_filter=true,
                maximum_bytes_billed=<bytes>
            ) }}

            -- In the source CTE, filter on the source's actual partition column
            -- with a compile-time literal anchor for partition pruning:
            {% if max_anchor and is_incremental() %}
            where closed_at >= timestamp_sub(timestamp(date '{{ max_anchor }}'),
                                              interval {{ lookback_days }} day)
            {% else %}
            where closed_at >= timestamp_sub(current_timestamp(),
                                              interval {{ bootstrap_days }} day)
            {% endif %}
    -#}
    {%- set explicit_lookback = var('lookback_days', none) -%}
    {%- set test_mode = var('test_mode', false) -%}
    {%- set full_refresh_flag = flags.FULL_REFRESH -%}

    {%- if explicit_lookback is not none -%}
        {{ return(explicit_lookback | int) }}
    {%- elif test_mode -%}
        {{ return(test_mode_days | int) }}
    {%- elif full_refresh_flag -%}
        {{ return(none) }}
    {%- else -%}
        {{ return(default_days | int) }}
    {%- endif -%}
{% endmacro %}
