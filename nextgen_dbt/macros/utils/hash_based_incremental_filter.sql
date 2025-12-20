{% macro hash_based_incremental_filter(
    unique_key_columns,
    hash_column='source_row_hash',
    target_table=this
) %}
    {#-
        Hash-based incremental filtering macro for Bronze, Silver, and Gold layer models.
        
        Pure change detection: Standardizes the (unique_key, source_row_hash) NOT IN pattern.
        This ensures consistent incremental filtering across all models.
        
        Applies conditional incremental logic:
        - Non-incremental runs: Returns '1=1' (no filtering, load all data)
        - Incremental runs: Filters out records where (unique_key, hash) already exists in target
        
        Args:
            unique_key_columns: List of column names that form the unique key (e.g., ['transaction_hash', 'event_index'])
                              Can be a single string for single-column keys (e.g., 'block_number')
            hash_column: Name of the hash column (default: 'source_row_hash')
            target_table: Target table to check for existing records (default: this)
        
        Usage Examples:
            -- Single-column unique key (blocks):
            where {{ hash_based_incremental_filter('block_number', hash_column='source_row_hash') }}
            
            -- Multi-column unique key (events):
            where {{ hash_based_incremental_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash') }}
            
            -- Multi-column unique key (traces):
            where {{ hash_based_incremental_filter(['transaction_hash', 'trace_index'], hash_column='source_row_hash') }}
        
        Note:
        - Macro handles incremental check internally, so no {% if is_incremental() %} needed
        - Date-based performance filtering should be applied separately on source data using date_based_incremental_filter
        - This macro focuses purely on change detection (hash-based), not performance optimization
    -#}
    {% if is_incremental() %}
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
        )
    {% else %}
        -- Non-incremental run: load all data (no filtering)
        1=1
    {% endif %}
{% endmacro %}

