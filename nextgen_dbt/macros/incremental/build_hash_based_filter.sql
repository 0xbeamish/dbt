{% macro build_hash_based_filter(
    unique_key_columns,
    hash_column='source_row_hash',
    target_table=this,
    date_column='block_date',
    lookback_days=3
) %}
    {#-
        Hash-based incremental filtering with date-scoped NOT IN subquery.

        Checks is_incremental() internally - returns 1=1 when target doesn't exist
        (full-refresh or first run), otherwise performs hash-based change detection.

        Uses tuple NOT IN with NULL guards for safe anti-join semantics:
        - Non-correlated subquery avoids column resolution ambiguity
        - IS NOT NULL guards in subquery prevent NOT IN returning UNKNOWN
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
            - SQL filter condition with date-scoped NOT IN when incremental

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
                where block_date >= dateadd(day, -4, sysdate()::date)
                  and block_number is not null
                  and source_row_hash is not null
            )

        Benefits:
            - Prevents full table scan (critical for 100B+ row tables)
            - Uses +1 buffer (queries target table, like predicates)
            - Consistent with decoded_events pattern
            - 98%+ scan reduction on target table
            - No is_incremental() wrapper needed in models
            - NULL-safe: IS NOT NULL guards prevent NOT IN UNKNOWN behavior

        Safety Design:
            This macro queries the TARGET table, so it uses lookback_days + 1 (like predicates).
            This ensures the target check window is slightly wider than source selection,
            preventing edge records from being incorrectly marked as "new".

        Change Note (2026-02-24):
            Reverted from NOT EXISTS back to NOT IN with NULL guards.

            The NOT EXISTS version (PR #2844, 2026-01-21) had a column resolution bug:
            In correlated subqueries, unqualified column names resolve to the subquery's
            own table first. Since the target table has the same column names as the outer
            query (block_number, source_row_hash, etc.), the NOT EXISTS conditions became
            self-comparisons (_existing.col = _existing.col → always TRUE), causing the
            filter to reject ALL rows and insert 0 rows on every incremental run.

            Fix: Revert to non-correlated NOT IN (no column ambiguity) with IS NOT NULL
            guards in the subquery to prevent NOT IN returning UNKNOWN when NULLs exist.

        TODO: NOT EXISTS would be preferable (cleaner anti-join semantics, smaller optimizer
            footprint). The column resolution bug can be fixed by renaming the hash column
            alias in models to something unique (e.g., _src_row_hash) so it doesn't collide
            with the target table's column name. Unique key columns would also need qualifying
            via a new source_alias parameter. This requires a batched update across all 214+
            models that call this macro. Worth revisiting if 4-day window sizes grow past
            ~100M rows (currently Ethereum traces peaks at ~59M).
    -#}
    {%- if not is_incremental() or lookback_days is none -%}
    1=1
    {%- else -%}
    {%- if unique_key_columns is string -%}
        {%- set unique_key_list = [unique_key_columns] -%}
    {%- else -%}
        {%- set unique_key_list = unique_key_columns -%}
    {%- endif -%}
    {%- set all_columns = unique_key_list + [hash_column] -%}
    (
        {{ all_columns | join(', ') }}
    ) not in (
        select {{ all_columns | join(', ') }}
        from {{ target_table }}
        where {{ date_column }} >= dateadd(day, -{{ lookback_days + 1 }}, sysdate()::date)
        {%- for col in all_columns %}
          and {{ col }} is not null
        {%- endfor %}
    )
    {%- endif -%}
{% endmacro %}
