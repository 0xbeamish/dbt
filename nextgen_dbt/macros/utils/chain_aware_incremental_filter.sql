{% macro chain_aware_incremental_filter(
    table_alias,
    unique_key_columns,
    date_column='block_date',
    hash_column=none,
    chain_id_column='artemis_chain_id',
    existing_chains_cte='existing_chains',
    target_table=this,
    lookback_days=3
) %}
    {#-
        Chain-aware incremental filtering macro for unified layer models.

        Combines chain-aware logic (new chains get full load) with optional hash-based filtering
        (existing chains skip unchanged records). This provides the best of both worlds:
        - Preserves seamless new chain onboarding (full load for new chains)
        - Adds efficiency for existing chains (only processes changed records)
        - Supports aggregate models (hash_column=none for date-only filtering)
        
        Applies conditional incremental logic:
        - Non-incremental runs: Returns '1=1' (no filtering, load all data)
        - New chains (not in target table): Full load (no filtering, all historical data)
        - Existing chains (in target table): Hash-based incremental (only changed records in lookback window)
        
        Args:
            table_alias: Alias of the source table in the query (e.g., 'gb', 'ge', 'gt', 'gtx')
            unique_key_columns: List of column names that form the unique key (e.g., ['transaction_hash', 'event_index'])
                              Can be a single string for single-column keys (e.g., 'block_number')
                              Note: artemis_chain_id is automatically included in the unique key check
            date_column: Name of the date column to filter on (default: 'block_date')
            hash_column: Name of the hash column (default: 'source_row_hash'). Set to none to skip hash filtering.
            chain_id_column: Name of the chain ID column (default: 'artemis_chain_id')
            existing_chains_cte: Name of the CTE containing existing chain IDs (default: 'existing_chains')
            target_table: Target table to check for existing records (default: this)
            lookback_days: Number of days to look back for hash-based filtering (default: 3)
        
        Usage Examples:
            -- Single-column unique key (blocks) with hash:
            where {{ chain_aware_incremental_filter('gb', 'block_number') }}

            -- Multi-column unique key (events) with hash:
            where {{ chain_aware_incremental_filter('ge', ['transaction_hash', 'event_index']) }}

            -- Multi-column unique key (traces) with hash:
            where {{ chain_aware_incremental_filter('gt', ['transaction_hash', 'trace_index']) }}

            -- Multi-column unique key (transactions) with hash:
            where {{ chain_aware_incremental_filter('gtx', 'transaction_hash') }}

            -- Aggregate model without hash (balances):
            where {{ chain_aware_incremental_filter('c', ['transaction_hash', 'event_index'], hash_column=none) }}
            
        Note: 
        - Macro handles incremental check internally, so no {% if is_incremental() %} needed
        - Requires existing_chains CTE in the model (standard pattern for unified layer models)
        - Hash-based filtering includes timestamp lookback for performance (only checks recent records)
        - artemis_chain_id is automatically included in unique key check (required for cross-chain deduplication)
        
        Example Generated SQL:
        
        -- Scenario 1: Non-incremental run
        -- Input: chain_aware_incremental_filter('gb', 'block_number')
        -- Output:
        1=1
        
        -- Scenario 2: Incremental run - New chain (Base, not in target table)
        -- Input: chain_aware_incremental_filter('gb_base', 'block_number')
        -- Output:
        (
            gb_base.artemis_chain_id not in (
                select artemis_chain_id from existing_chains
            )
            or (
                gb_base.artemis_chain_id in (
                    select artemis_chain_id from existing_chains
                )
                and (
                    gb_base.block_number,
                    gb_base.artemis_chain_id,
                    gb_base.source_row_hash
                ) not in (
                    select
                        block_number,
                        artemis_chain_id,
                        source_row_hash
                    from GOLD.UNIFIED.fact_evm_blocks
                    where artemis_chain_id = gb_base.artemis_chain_id
                    and block_date >= dateadd(day, -3, sysdate())
                )
            )
        )
        -- Result: New chain passes first condition, loads all data (no hash check)
        
        -- Scenario 3: Incremental run - Existing chain (Ethereum, single-column key)
        -- Input: chain_aware_incremental_filter('gb', 'block_number')
        -- Output:
        (
            gb.artemis_chain_id not in (
                select artemis_chain_id from existing_chains
            )
            or (
                gb.artemis_chain_id in (
                    select artemis_chain_id from existing_chains
                )
                and (
                    gb.block_number,
                    gb.artemis_chain_id,
                    gb.source_row_hash
                ) not in (
                    select
                        block_number,
                        artemis_chain_id,
                        source_row_hash
                    from GOLD.UNIFIED.fact_evm_blocks
                    where artemis_chain_id = gb.artemis_chain_id
                    and block_date >= dateadd(day, -3, sysdate())
                )
            )
        )
        -- Result: Existing chain, first condition fails, second condition applies hash check
        
        -- Scenario 4: Incremental run - Existing chain (Ethereum, multi-column key)
        -- Input: chain_aware_incremental_filter('ge', ['transaction_hash', 'event_index'])
        -- Output:
        (
            ge.artemis_chain_id not in (
                select artemis_chain_id from existing_chains
            )
            or (
                ge.artemis_chain_id in (
                    select artemis_chain_id from existing_chains
                )
                and (
                    ge.transaction_hash,
                    ge.event_index,
                    ge.artemis_chain_id,
                    ge.source_row_hash
                ) not in (
                    select
                        transaction_hash,
                        event_index,
                        artemis_chain_id,
                        source_row_hash
                    from GOLD.UNIFIED.fact_evm_events
                    where artemis_chain_id = ge.artemis_chain_id
                    and block_date >= dateadd(day, -3, sysdate())
                )
            )
        )
        -- Result: Existing chain with multi-column key, hash check includes all key columns
    -#}
    {% if is_incremental() %}
        {#- 
            SECTION 1: Handle single vs multi-column unique keys
            Example: 'block_number' → ['block_number']
            Example: ['transaction_hash', 'event_index'] → ['transaction_hash', 'event_index']
        -#}
        {%- if unique_key_columns is string -%}
            {%- set unique_key_list = [unique_key_columns] -%}
        {%- else -%}
            {%- set unique_key_list = unique_key_columns -%}
        {%- endif -%}
        {%- set unique_key_str = unique_key_list | join(', ') -%}
        
        {#-
            SECTION 2: Generate incremental filter condition
            Generated SQL structure:
            (
                -- Condition 1: New chain (full load)
                table_alias.artemis_chain_id not in (select artemis_chain_id from existing_chains)
                or
                -- Condition 2: Existing chain (hash-based incremental)
                (
                    table_alias.artemis_chain_id in (select artemis_chain_id from existing_chains)
                    and (unique_key, artemis_chain_id, source_row_hash) not in (...)
                )
            )
        -#}
        (
            {#- 
                SECTION 2A: New chain condition
                Generated SQL example:
                gb.artemis_chain_id not in (
                    select artemis_chain_id from existing_chains
                )
                Result: If true, loads all data for new chain (no hash check)
            -#}
            -- New chain: Full load (all historical data, no filtering)
            -- If chain doesn't exist in target → load all data (full load for new chain)
            -- Uses chain_id_column already present in gold table rows (no chain-specific code needed)
            -- Note: DISTINCT is defensive - existing_chains CTE should already be distinct, but this ensures correctness
            {{ table_alias }}.{{ chain_id_column }} not in (
                select distinct {{ chain_id_column }} from {{ existing_chains_cte }}
            )
            {#- 
                SECTION 2B: Existing chain condition
                Generated SQL example:
                or (
                    gb.artemis_chain_id in (
                        select artemis_chain_id from existing_chains
                    )
                    and (
                        gb.block_number,
                        gb.artemis_chain_id,
                        gb.source_row_hash
                    ) not in (
                        select block_number, artemis_chain_id, source_row_hash
                        from GOLD.UNIFIED.fact_evm_blocks
                        where artemis_chain_id = gb.artemis_chain_id
                        and block_date >= dateadd(day, -3, sysdate())
                    )
                )
                Result: If true, applies hash-based filtering for existing chain
            -#}
            -- Existing chain: Incremental (with optional hash-based filtering)
            -- If chain exists → use date filtering (and optionally hash-based filtering to skip unchanged records)
            -- Note: DISTINCT is defensive - existing_chains CTE should already be distinct, but this ensures correctness
            or (
                {{ table_alias }}.{{ chain_id_column }} in (
                    select distinct {{ chain_id_column }} from {{ existing_chains_cte }}
                )
                and {{ table_alias }}.{{ date_column }} >= dateadd(day, -{{ lookback_days }}, sysdate())
                {% if hash_column is not none %}
                    and (
                        {#-
                            SECTION 2B-1: Build unique key tuple with table alias
                            Single-column example: gb.block_number,
                            Multi-column example: ge.transaction_hash, ge.event_index,
                        -#}
                        -- Build unique key with table alias prefix (hash filtering enabled)
                        {% for col in unique_key_list %}
                            {{ table_alias }}.{{ col }}{% if not loop.last %}, {% endif %}
                        {% endfor %},
                        {{ table_alias }}.{{ chain_id_column }},
                        {{ table_alias }}.{{ hash_column }}
                    ) not in (
                        {#-
                            SECTION 2B-2: Build target table subquery
                            Single-column example:
                            select block_number, artemis_chain_id, source_row_hash
                            from GOLD.UNIFIED.fact_evm_blocks
                            where artemis_chain_id = gb.artemis_chain_id
                            and block_date >= dateadd(day, -3, sysdate())

                            Multi-column example:
                            select transaction_hash, event_index, artemis_chain_id, source_row_hash
                            from GOLD.UNIFIED.fact_evm_events
                            where artemis_chain_id = ge.artemis_chain_id
                            and block_date >= dateadd(day, -3, sysdate())
                        -#}
                        -- Check against target table (only recent records for performance)
                        select
                            {% for col in unique_key_list %}
                                {{ col }}{% if not loop.last %}, {% endif %}
                            {% endfor %},
                            {{ chain_id_column }},
                            {{ hash_column }}
                from {{ target_table }}
                where {{ chain_id_column }} = {{ table_alias }}.{{ chain_id_column }}
                        and {{ date_column }} >= dateadd(day, -{{ lookback_days }}, sysdate())
                    )
                {% endif %}
            )
        )
    {% else %}
        {#- 
            SECTION 3: Non-incremental run
            Generated SQL: 1=1
            Result: No filtering, loads all data
        -#}
        -- Non-incremental run: load all data (no filtering)
        1=1
    {% endif %}
{% endmacro %}

