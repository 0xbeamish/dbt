{% macro date_based_incremental_filter(
    date_column='block_date',
    target_table=this,
    lookback_days=3
) %}
    {#-
        Date/Timestamp-based incremental filtering macro for all layers.

        Standardizes the incremental filtering pattern using max(date/timestamp) from target table.
        This ensures consistent incremental filtering across layers that don't use hash-based filtering.
        
        Works with both DATE and TIMESTAMP columns - Snowflake's dateadd() function handles both types.

        Applies conditional incremental logic:
        - Non-incremental runs: Returns '1=1' (no filtering, load all data)
        - Incremental runs: Filters records where date/timestamp >= max(date/timestamp) - lookback_days

        Args:
            date_column: Name of the date or timestamp column to filter on (default: 'block_date')
                         Accepts both DATE and TIMESTAMP types
            target_table: Target table to check for max date/timestamp (default: this)
            lookback_days: Number of days to look back from max date/timestamp (default: 3)

        Usage Examples:
            -- Gold layer with DATE column (3-day lookback):
            where {{ date_based_incremental_filter(date_column='block_date', lookback_days=3) }}

            -- RAW/Bronze layer with TIMESTAMP column (5-day lookback):
            where {{ date_based_incremental_filter(date_column='block_timestamp', lookback_days=5) }}

            -- Custom date column (5-day lookback):
            where {{ date_based_incremental_filter(date_column='created_date', lookback_days=5) }}

            -- Explicit all parameters:
            where {{ date_based_incremental_filter(
                date_column='block_date',
                lookback_days=3
            ) }}

        Note: Macro handles incremental check internally, so no {% if is_incremental() %} needed
    -#}
    {% if is_incremental() %}
        {{ date_column }} >= dateadd(day, -{{ lookback_days }}, (select max({{ date_column }}) from {{ target_table }}))
    {% else %}
        -- Non-incremental run: load all data (no filtering)
        1=1
    {% endif %}
{% endmacro %}
