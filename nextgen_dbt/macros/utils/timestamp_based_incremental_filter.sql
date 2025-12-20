{% macro timestamp_based_incremental_filter(
    timestamp_column='block_timestamp',
    target_table=this,
    lookback_days=3
) %}
    {#-
        Timestamp-based incremental filtering macro for RAW and Bronze layers.

        Similar to date_based_incremental_filter but works with TIMESTAMP columns
        instead of DATE columns. Used when filtering RAW data that only has
        block_timestamp (before block_date is computed in Bronze).

        Applies conditional incremental logic:
        - Non-incremental runs: Returns '1=1' (no filtering, load all data)
        - Incremental runs: Filters records where timestamp >= max(timestamp) - lookback_days

        Args:
            timestamp_column: Name of the timestamp column to filter on (default: 'block_timestamp')
            target_table: Target table to check for max timestamp (default: this)
            lookback_days: Number of days to look back from max timestamp (default: 3)

        Usage Examples:
            -- Bronze layer filtering RAW (3-day lookback):
            where {{ timestamp_based_incremental_filter('block_timestamp', lookback_days=3) }}

            -- Custom timestamp column (5-day lookback):
            where {{ timestamp_based_incremental_filter('created_at', lookback_days=5) }}

            -- With named parameters:
            where {{ timestamp_based_incremental_filter(
                timestamp_column='block_timestamp',
                lookback_days=3
            ) }}

        Note: Macro handles incremental check internally, so no {% if is_incremental() %} needed
    -#}
    {% if is_incremental() %}
        {{ timestamp_column }} >= dateadd(day, -{{ lookback_days }}, (select max({{ timestamp_column }}) from {{ target_table }}))
    {% else %}
        -- Non-incremental run: load all data (no filtering)
        1=1
    {% endif %}
{% endmacro %}
