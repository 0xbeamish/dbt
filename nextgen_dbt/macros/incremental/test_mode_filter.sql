{% macro test_mode_filter(
    timestamp_column='block_timestamp',
    lookback_days=14
) %}
    {#-
        Test mode filtering macro for limiting data during testing.
        
        Filters data to trailing N days when test_mode is enabled.
        Supports custom date ranges via test_start_date and test_end_date vars.
        
        Applies conditional logic:
        - test_mode=false: Returns '1=1' (no filtering, all data)
        - test_mode=true with no date vars: Filters to last N days (default: 14)
        - test_mode=true with date vars: Filters to custom date range
        
        Args:
            timestamp_column: Name of the timestamp column to filter on (default: 'block_timestamp')
            lookback_days: Number of trailing days to include when no custom dates provided (default: 14)
        
        Usage Examples:
            -- Default test mode (last 14 days):
            where {{ test_mode_filter() }}
            
            -- Custom lookback (last 7 days):
            where {{ test_mode_filter(lookback_days=7) }}
            
            -- With custom dates via --vars:
            -- dbt build --vars '{"test_mode": true, "test_start_date": "2024-01-01", "test_end_date": "2024-01-02"}'
        
        Note: Macro checks test_mode var internally, so no {% if var("test_mode") %} needed
    -#}
    {% if var("test_mode", false) %}
        {% set test_start = var("test_start_date", none) %}
        {% set test_end = var("test_end_date", none) %}
        {{ timestamp_column }} >= coalesce(
            {% if test_start is not none %}'{{ test_start }}'::date{% else %}null{% endif %},
            dateadd(day, -{{ lookback_days }}, current_date)
        )
        and {{ timestamp_column }} < coalesce(
            {% if test_end is not none %}'{{ test_end }}'::date{% else %}null{% endif %},
            current_date
        )
    {% else %}
        -- Test mode disabled: load all data (no filtering)
        1=1
    {% endif %}
{% endmacro %}

