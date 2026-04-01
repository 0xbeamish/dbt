{% macro get_lookback_days(default_days=3, test_mode_days=1) %}
    {#-
        Returns the effective lookback_days for incremental filtering.
        
        Single source of truth for date-based incremental windows.
        All models should call this instead of var('lookback_days', 3) directly.
        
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
        
        Usage:
            {% set lookback_days = get_lookback_days() %}
            
            -- Then use in config and filters:
            {{ config(
                incremental_predicates=[
                    build_date_pred_filter(lookback_days, 'block_date')
                ]
            ) }}
            
            where {{ build_date_cte_filter('block_date', lookback_days) }}
        
        Examples:
            dbt run                                              → 3 days
            dbt run --vars '{"lookback_days": 7}'               → 7 days
            dbt run --vars '{"test_mode": true}'                → 1 day (pred: 2 days)
            dbt run --vars '{"test_mode": true, "lookback_days": 5}' → 5 days
            dbt run --full-refresh                              → none (all data)
            dbt run --full-refresh --vars '{"lookback_days": 30}' → 30 days
            dbt run --full-refresh --vars '{"test_mode": true}' → 1 day

        Logging:
            By default, no per-model logging. Use debug_logging=true for verbose output:
            dbt run --vars '{"debug_logging": true}'

            Run configuration is always printed once at start via on-run-start hook.
        
        Related:
            - dynamic_warehouse_prehook: Uses test_mode for warehouse sizing
            - build_date_pred_filter: Uses lookback_days for target predicates
            - build_date_cte_filter: Uses lookback_days for source filtering (returns 1=1 when none)
            - build_hash_based_filter: Uses is_incremental() to determine if target can be queried
    -#}
    {%- set explicit_lookback = var('lookback_days', none) -%}
    {%- set test_mode = var('test_mode', false) -%}
    {%- set full_refresh_flag = flags.FULL_REFRESH -%}
    {%- set debug_logging = var('debug_logging', false) -%}

    {#- Debug logging - only when debug_logging=true (opt-in for troubleshooting) -#}
    {%- if debug_logging -%}
        {{ log("get_lookback_days() for " ~ this ~ ": explicit_lookback=" ~ explicit_lookback ~ ", test_mode=" ~ test_mode ~ ", flags.FULL_REFRESH=" ~ full_refresh_flag, info=true) }}
    {%- endif -%}

    {%- if explicit_lookback is not none -%}
        {%- if debug_logging -%}
            {{ log("  → returning explicit_lookback: " ~ explicit_lookback, info=true) }}
        {%- endif -%}
        {{ return(explicit_lookback | int) }}
    {%- elif test_mode -%}
        {%- if debug_logging -%}
            {{ log("  → returning test_mode_days: " ~ test_mode_days, info=true) }}
        {%- endif -%}
        {{ return(test_mode_days | int) }}
    {%- elif full_refresh_flag -%}
        {%- if debug_logging -%}
            {{ log("  → returning none (full refresh)", info=true) }}
        {%- endif -%}
        {{ return(none) }}
    {%- else -%}
        {%- if debug_logging -%}
            {{ log("  → returning default_days: " ~ default_days, info=true) }}
        {%- endif -%}
        {{ return(default_days | int) }}
    {%- endif -%}
{% endmacro %}
