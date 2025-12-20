{% macro date_based_incremental_filter(
    date_column='block_date',
    target_table=this,
    lookback_days=3
) %}
    {#-
        Date-based incremental filtering macro for Gold and other layers.

        Standardizes the date-based incremental pattern using max(date) from target table.
        This ensures consistent incremental filtering across layers that don't use hash-based filtering.

        Applies conditional incremental logic:
        - Non-incremental runs: Returns '1=1' (no filtering, load all data)
        - Incremental runs: Filters records where date >= max(date) - lookback_days

        Args:
            date_column: Name of the date column to filter on (default: 'block_date')
            target_table: Target table to check for max date (default: this)
            lookback_days: Number of days to look back from max date (default: 3)

        Usage Examples:
            -- Gold layer (3-day lookback):
            where {{ date_based_incremental_filter(lookback_days=3) }}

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
