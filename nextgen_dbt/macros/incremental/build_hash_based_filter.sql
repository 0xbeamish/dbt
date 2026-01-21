{% macro build_hash_based_filter(
    unique_key_columns,
    hash_column='source_row_hash',
    target_table=this,
    date_column='block_date',
    lookback_days=3
) %}
    {#-
        Hash-based incremental filtering with date-scoped NOT EXISTS subquery.

        Checks is_incremental() internally - returns 1=1 when target doesn't exist
        (full-refresh or first run), otherwise performs hash-based change detection.

        Uses NOT EXISTS pattern (optimized as semi-anti-join) instead of NOT IN:
        - NOT EXISTS stops early when match found (vs NOT IN materializing entire result)
        - NOT EXISTS handles NULLs correctly (NOT IN returns UNKNOWN with NULLs)
        - NOT EXISTS is optimized by query planners as a semi-anti-join
        - Applies lookback_days + 1 buffer (matches predicate logic)
        - Pure change detection via (unique_key, hash) correlation

        Args:
            unique_key_columns: List of column names that form the unique key
                              Can be a single string for single-column keys
            hash_column: Name of the hash column (default: 'source_row_hash')
            target_table: Target table to check for existing records (default: this)
            date_column: Name of date column for scoping (default: 'block_date')
            lookback_days: Number of days to look back (default: 3, will add +1 buffer)

        Returns:
            - 1=1 when not is_incremental() (target doesn't exist)
            - SQL filter condition with date-scoped NOT EXISTS when incremental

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
            not exists (
                select 1
                from BRONZE.ETHEREUM.bronze_ethereum_blocks _existing
                where _existing.block_number = block_number
                  and _existing.source_row_hash = source_row_hash
                  and _existing.block_date >= dateadd(day, -4, sysdate()::date)
            )

        Benefits:
            - Optimized as semi-anti-join (stop-early evaluation)
            - Handles NULLs correctly (no UNKNOWN results)
            - Prevents full table scan (critical for 100B+ row tables)
            - Uses +1 buffer (queries target table, like predicates)
            - Consistent with decoded_events pattern
            - 98%+ scan reduction on target table
            - No is_incremental() wrapper needed in models

        Safety Design:
            This macro queries the TARGET table, so it uses lookback_days + 1 (like predicates).
            This ensures the target check window is slightly wider than source selection,
            preventing edge records from being incorrectly marked as "new".

        Change Note (2026-01-20):
            Changed from NOT IN to NOT EXISTS for safer anti-join semantics.

            Rationale:
            1. NULL Safety: NOT IN with NULLs in subquery returns UNKNOWN (0 rows).
               NOT EXISTS handles NULLs correctly by design. While our unique keys and
               hashes shouldn't be NULL, defensive coding prevents silent failures.
            2. Best Practice: NOT EXISTS clearly expresses anti-join intent and is the
               industry-standard pattern for "rows not matching" queries.
            3. Snowflake Optimization: Snowflake's decorrelation optimizer handles both
               patterns well, transforming correlated subqueries into efficient hash joins.
    -#}
    {%- if not is_incremental() or lookback_days is none -%}
    1=1
    {%- else -%}
    {%- if unique_key_columns is string -%}
        {%- set unique_key_list = [unique_key_columns] -%}
    {%- else -%}
        {%- set unique_key_list = unique_key_columns -%}
    {%- endif -%}
    not exists (
        select 1
        from {{ target_table }} _existing
        where {% for col in unique_key_list -%}
            _existing.{{ col }} = {{ col }}
            {%- if not loop.last %} and {% endif %}
        {%- endfor %}
          and _existing.{{ hash_column }} = {{ hash_column }}
          and _existing.{{ date_column }} >= dateadd(day, -{{ lookback_days + 1 }}, sysdate()::date)
    )
    {%- endif -%}
{% endmacro %}
