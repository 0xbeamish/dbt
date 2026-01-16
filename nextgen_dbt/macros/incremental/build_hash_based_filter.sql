{% macro build_hash_based_filter(
    unique_key_columns,
    hash_column='source_row_hash',
    target_table=this,
    date_column='block_date',
    lookback_days=3
) %}
    {#-
        Hash-based incremental filtering with date-scoped subquery.

        Checks is_incremental() internally - returns 1=1 when target doesn't exist
        (full-refresh or first run), otherwise performs hash-based change detection.

        Mirrors the predicate/CTE filtering pattern from decoded_events refactor:
        - Uses NOT IN with date-scoped subquery (prevents full table scan)
        - Applies lookback_days + 1 buffer (matches predicate logic)
        - Pure change detection via (unique_key, hash) matching

        Args:
            unique_key_columns: List of column names that form the unique key
                              Can be a single string for single-column keys
            hash_column: Name of the hash column (default: 'source_row_hash')
            target_table: Target table to check for existing records (default: this)
            date_column: Name of date column for scoping (default: 'block_date')
            lookback_days: Number of days to look back (default: 3, will add +1 buffer)

        Returns:
            - 1=1 when not is_incremental() (target doesn't exist)
            - SQL filter condition with date-scoped subquery when incremental

        Usage:
            {% set lookback_days = get_lookback_days() %}
            
            -- No is_incremental() wrapper needed - macro handles it internally
            where {{ build_hash_based_filter('block_number', lookback_days=lookback_days) }}

            -- Multi-column unique key
            where {{ build_hash_based_filter(
                ['transaction_hash', 'event_index'],
                lookback_days=lookback_days
            ) }}

        Example Output (not is_incremental, e.g. --full-refresh):
            1=1

        Example Output (is_incremental, lookback_days=3):
            (block_number, source_row_hash) not in (
                select block_number, source_row_hash
                from BRONZE.ETHEREUM.bronze_ethereum_blocks
                where block_date >= dateadd(day, -4, sysdate())
            )

        Benefits:
            - Prevents full table scan (critical for 100B+ row tables)
            - Uses +1 buffer (queries target table, like predicates)
            - Consistent with decoded_events pattern
            - 98%+ scan reduction on target table
            - No is_incremental() wrapper needed in models

        Safety Design:
            This macro queries the TARGET table, so it uses lookback_days + 1 (like predicates).
            This ensures the target check window is slightly wider than source selection,
            preventing edge records from being incorrectly marked as "new".
    -#}
    {%- if not is_incremental() or lookback_days is none -%}
    1=1
    {%- else -%}
    {%- if unique_key_columns is string -%}
        {%- set unique_key_list = [unique_key_columns] -%}
    {%- else -%}
        {%- set unique_key_list = unique_key_columns -%}
    {%- endif -%}
    {%- set unique_key_str = unique_key_list | join(', ') -%}
    (
        {{ unique_key_str }}, {{ hash_column }}
    ) not in (
        select {{ unique_key_str }}, {{ hash_column }}
        from {{ target_table }}
        where {{ date_column }} >= dateadd(day, -{{ lookback_days + 1 }}, sysdate())
    )
    {%- endif -%}
{% endmacro %}
