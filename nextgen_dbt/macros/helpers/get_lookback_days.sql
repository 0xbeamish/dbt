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
        
        Related:
            - dynamic_warehouse_prehook: Uses test_mode for warehouse sizing
            - build_date_pred_filter: Uses lookback_days for target predicates
            - build_date_cte_filter: Uses lookback_days for source filtering (returns 1=1 when none)
            - build_hash_based_filter: Uses is_incremental() to determine if target can be queried
    -#}
    {%- set explicit_lookback = var('lookback_days', none) -%}
    {%- if explicit_lookback is not none -%}
        {{ return(explicit_lookback | int) }}
    {%- elif var('test_mode', false) -%}
        {{ return(test_mode_days | int) }}
    {%- elif flags.FULL_REFRESH -%}
        {{ return(none) }}
    {%- else -%}
        {{ return(default_days | int) }}
    {%- endif -%}
{% endmacro %}
