{% macro update_registry_for_fact_table(fact_type) %}
    {#-
        Post-hook to update registry immediately after fact table runs

        Executes direct SQL to update registry without waiting for separate dbt run.
        This is the "glue" that ensures registry stays current.

        Usage in model config:
            {{ config(
                post_hook="{{ update_registry_for_fact_table('blocks') }}"
            ) }}

        Flow:
            1. Fact table runs (INSERT/UPDATE/MERGE)
            2. Post-hook fires → Direct SQL MERGE to registry
            3. Registry now has fresh data for next compilation

        Why this works:
            - Runs in same transaction/session as fact table
            - Uses direct SQL (no dbt model orchestration needed)
            - Updates registry immediately (no delay)
            - Outside DAG (doesn't affect dependencies)
    -#}

    {% if execute and is_incremental() %}
        -- Get chain ID map
        {% set chain_map = get_artemis_chain_id_map() %}
        {% set evm_chains = var('evm_chains', []) %}

        -- Generate registry scaffold for this fact type
        {% set scaffold_sql %}
            SELECT
                '{{ fact_type }}' as fact_type,
                artemis_chain_id
            FROM (VALUES
                {% for chain in evm_chains %}
                    {%- set supported_fact_types = chain.get('fact_types', ['blocks', 'events', 'traces', 'transactions']) -%}
                    {%- if fact_type in supported_fact_types -%}
                        {%- set chain_id = chain_map.get(chain.name | lower) -%}
                        ('{{ chain_id }}')
                        {%- if not loop.last -%},{%- endif -%}
                    {%- endif -%}
                {% endfor %}
            ) AS chains(artemis_chain_id)
        {% endset %}

        -- Get stats from fact table that just ran
        -- CONDITIONAL LOGIC: Prevents full table scans while maintaining accuracy
        --
        -- Strategy:
        -- - NEW chains (not in registry): Scan ALL data to get accurate first_seen_at (one-time cost)
        -- - EXISTING chains (in registry): Only scan recent data (fast, efficient)
        --
        -- Why this is necessary:
        -- - Registry must accurately track "by chain, the contents present within the table"
        -- - Can't just look at last N days - need full picture for new chains
        -- - But can optimize for existing chains (most common case)
        {% set fact_stats_sql %}
            WITH existing_chains AS (
                -- Chains already tracked in registry
                SELECT DISTINCT artemis_chain_id
                FROM CORE.EVM.fact_evm_chain_registry
                WHERE fact_type = '{{ fact_type }}'
                  AND last_processed_at IS NOT NULL
            )
            SELECT
                '{{ fact_type }}' as fact_type,
                artemis_chain_id,
                MIN(block_date) as first_seen_at,
                MAX(block_date) as last_seen_at,
                COUNT(*) as record_count,
                MAX(ingested_at) as last_processed_at
            FROM {{ this }}
            WHERE
                -- NEW chain: Scan all data (one-time cost for accurate tracking)
                artemis_chain_id NOT IN (SELECT artemis_chain_id FROM existing_chains)
                OR
                -- EXISTING chain: Only scan recent data (fast, leverages clustering)
                (artemis_chain_id IN (SELECT artemis_chain_id FROM existing_chains)
                 AND block_date >= DATEADD(day, -{{ var('lookback_days', 3) + 1 }}, CURRENT_TIMESTAMP()))
            GROUP BY 1, 2
        {% endset %}

        -- MERGE into registry
        MERGE INTO CORE.EVM.fact_evm_chain_registry AS target
        USING (
            -- Combine scaffold with actual stats
            SELECT
                s.fact_type,
                s.artemis_chain_id,
                f.first_seen_at,
                f.last_seen_at,
                COALESCE(f.record_count, 0) as record_count,
                f.last_processed_at
            FROM ({{ scaffold_sql }}) s
            LEFT JOIN ({{ fact_stats_sql }}) f
                ON s.fact_type = f.fact_type
                AND s.artemis_chain_id = f.artemis_chain_id
        ) AS source
        ON target.fact_type = source.fact_type
           AND target.artemis_chain_id = source.artemis_chain_id
        WHEN MATCHED AND source.record_count > 0 THEN
            UPDATE SET
                -- Keep earliest date ever seen
                first_seen_at = CASE
                    WHEN target.first_seen_at IS NULL THEN source.first_seen_at
                    WHEN source.first_seen_at < target.first_seen_at THEN source.first_seen_at
                    ELSE target.first_seen_at
                END,
                -- Keep latest date ever seen
                last_seen_at = CASE
                    WHEN target.last_seen_at IS NULL THEN source.last_seen_at
                    WHEN source.last_seen_at > target.last_seen_at THEN source.last_seen_at
                    ELSE target.last_seen_at
                END,
                -- Keep count from most recent scan (used for > 0 detection, not total count)
                -- For new chains: This is total count from full scan
                -- For existing chains: This is recent count from time-window scan
                record_count = source.record_count,
                last_processed_at = source.last_processed_at
        WHEN NOT MATCHED THEN
            INSERT (
                fact_type,
                artemis_chain_id,
                first_seen_at,
                last_seen_at,
                record_count,
                last_processed_at
            )
            VALUES (
                source.fact_type,
                source.artemis_chain_id,
                source.first_seen_at,
                source.last_seen_at,
                source.record_count,
                source.last_processed_at
            )
    {% else %}
        -- Full refresh or first run - registry will be built separately
        SELECT 1 WHERE FALSE
    {% endif %}
{% endmacro %}
