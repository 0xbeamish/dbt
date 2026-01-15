{% macro build_hash_based_filter(
    unique_key_columns,
    hash_column='source_row_hash',
    target_table=this,
    date_column='block_date',
    lookback_days=3
) %}
    {#-
        Hash-based incremental filtering with date-scoped subquery (FILTER ONLY - no is_incremental).

        Mirrors the predicate/CTE filtering pattern from decoded_events refactor:
        - Uses NOT IN with date-scoped subquery (prevents full table scan)
        - Applies lookback_days + 1 buffer (matches predicate logic)
        - Pure change detection via (unique_key, hash) matching

        IMPORTANT: This macro does NOT check is_incremental(). The calling model must
        wrap this in {% if is_incremental() %} to follow best practices.

        Args:
            unique_key_columns: List of column names that form the unique key
                              Can be a single string for single-column keys
            hash_column: Name of the hash column (default: 'source_row_hash')
            target_table: Target table to check for existing records (default: this)
            date_column: Name of date column for scoping (default: 'block_date')
            lookback_days: Number of days to look back (default: 3, will add +1 buffer)

        Returns:
            SQL filter condition with date-scoped subquery

        Usage:
            -- Model handles is_incremental check
            {% if not is_incremental() %}
                select * from source
            {% else %}
                select * from source
                where {{ build_hash_based_filter('block_number', lookback_days=3) }}
            {% endif %}

            -- Multi-column unique key with custom lookback
            {% if is_incremental() %}
                where {{ build_hash_based_filter(
                    ['transaction_hash', 'event_index'],
                    lookback_days=7
                ) }}
            {% endif %}

        Example Output (single-column, lookback_days=3):
            (block_number, source_row_hash) not in (
                select block_number, source_row_hash
                from BRONZE.ETHEREUM.bronze_ethereum_blocks
                where block_date >= dateadd(day, -4, sysdate())
            )

        Example Output (multi-column, lookback_days=7):
            (transaction_hash, event_index, source_row_hash) not in (
                select transaction_hash, event_index, source_row_hash
                from SILVER.ETHEREUM.silver_ethereum_events
                where block_date >= dateadd(day, -8, sysdate())
            )

        Benefits:
            - Prevents full table scan (critical for 100B+ row tables)
            - Uses +1 buffer (queries target table, like predicates)
            - Consistent with decoded_events pattern
            - 98%+ scan reduction on target table

        Safety Design:
            This macro queries the TARGET table, so it uses lookback_days + 1 (like predicates).
            This ensures the target check window is slightly wider than source selection,
            preventing edge records from being incorrectly marked as "new".
    -#}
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
{% endmacro %}
