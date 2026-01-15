{# Set configuration variables #}
{% set lookback_days = var('lookback_days', 3) %}
{% set decode_udf_version = var('decode_udf_version', 'v5.0') %}
{% set force_full_chains = var('force_full_chains', []) %}
{% set force_full_events = var('force_full_events', []) %}

{# Warehouse selection must be outside config() to avoid recursion #}
{% set warehouse_size = 'NEXTGEN_EVM_MEDIUM' if (execute and is_incremental()) else 'NEXTGEN_EVM_2XL' %}

{{ config(
    alias="decoded_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index", "artemis_chain_id"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_chain_event_date_pred_filter(lookback_days, force_full_chains, force_full_events)
    ],
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse=warehouse_size,
    database="CORE",
    schema="EVM"
) }}

-- CORE.EVM: EVM decoded event logs
-- Operates on EVM base table (fact_evm_events)
-- Joins to EVM event dimension and decodes via UDF
--
-- INCREMENTAL STRATEGY: Multi-stage chain-aware and event-aware hash-based incremental loading
--   Stage 0 (registry_data CTE): Query event signature registry ONCE
--     - Single scan of int_evm_event_signature_registry
--     - Used by both existing_chains and existing_event_signatures CTEs
--   Stage 1 (downstream_hashes CTE): Query downstream table ONCE, cache both hash types
--     - Single scan of {{ this }} table
--     - Caches both pre_enrichment_hash and final source_row_hash for filtering
--     - Filter logic matches incremental_predicates for consistency
--   Stage 2 (events CTE): Load events with date-based filtering
--     - New chains: Full load (all historical data)
--     - Existing chains + New event signatures: Full load for those specific events
--     - Existing chains + Existing events: Incremental window (lookback_days)
--     - Uses macro: build_chain_event_date_cte_filter()
--   Stage 3 (events_with_dim_hash CTE): Join dimension and compute pre-enrichment hash
--     - Joins dimension table (dim_events_silver)
--     - Computes hash including upstream + dimension fields (NO UDF output yet)
--   Stage 4 (pre_filtered_events CTE): Filter using cached pre-enrichment hash (BEFORE UDF)
--     - Hash-only check (no load_classification dependency)
--     - NULL hash = new data (new chain, new event, or forced reprocessing)
--     - Non-NULL hash = check if changed
--   Stage 5 (decoded_events CTE): Call UDF on pre-filtered rows only
--     - UDF operates on fewer rows compared to original implementation
--     - Computes final hash including UDF output
--   Stage 6 (filtered_decoded_events CTE): Filter using cached final hash (detects UDF changes)
--     - Hash-only check (no load_classification dependency)
--     - Catches cases where UDF output changed
--   This ensures:
--     - Single registry scan (existing_chains + existing_event_signatures from one query)
--     - Single downstream scan (downstream_hashes queried once)
--     - Consistent filter logic (predicates and CTEs use same macros)
--     - Efficient pre-filtering before expensive UDF calls
--     - Upstream change detection (Stage 4 pre-enrichment hash)
--     - Dimension change detection (Stage 4 pre-enrichment hash includes dim_events_silver)
--     - UDF change detection (Stage 6 final hash includes UDF output)
--     - Chain-aware logic preserved (new chains get full load)
--     - Event-aware logic preserved (new event signatures get full load per chain)

with registry_data as (
    -- OPTIMIZATION: Query int_evm_event_signature_registry ONCE
    -- Used by both existing_chains and existing_event_signatures CTEs
    -- This is a permanent registry that maintains ALL event signatures ever seen
    select
        artemis_chain_id,
        topic_0,
        indexed_topic_count
    from {{ ref('int_evm_chain_event_registry') }}
),

existing_chains as (
    -- Extract distinct chains from registry
    -- This prevents rare events from incorrectly appearing as "new chains"
    select distinct artemis_chain_id
    from registry_data
),

existing_event_signatures as (
    -- Extract event signatures from registry
    -- CRITICAL: This prevents the "time-bomb" bug where rare events (monthly/quarterly)
    -- incorrectly trigger full historical loads after falling out of lookback window
    -- Registry maintains ALL signatures ever seen, independent of lookback_days
    select distinct
        topic_0,
        indexed_topic_count,
        artemis_chain_id
    from registry_data
),

forced_chains as (
    -- UX ENHANCEMENT: Direct chain name filtering (no ID mapping needed)
    -- Example: --vars '{"force_full_chains": ["ethereum", "kaia"]}'
    {% if force_full_chains|length > 0 %}
    select chain from (values {{ "'" ~ (force_full_chains | map('lower') | list | join("'), ('")) ~ "'" }}) as t(chain)
    {% else %}
    select null::varchar as chain where false
    {% endif %}
),

downstream_hashes as (
    -- OPTIMIZATION: Query downstream table ONCE and cache both hash types
    -- Uses STORED hash columns (no recomputation needed)
    -- IMPORTANT: Filter logic mirrors incremental_predicates to ensure consistent behavior
    {% if is_incremental() %}
        select
            transaction_hash,
            event_index,
            artemis_chain_id,
            topic_0,
            indexed_topic_count,  -- Already stored (no computation)
            pre_enrichment_hash as existing_pre_enrichment_hash,  -- Use stored column
            source_row_hash as existing_final_hash  -- Use stored column
        from {{ this }}
        where
            {{ build_chain_event_date_cte_filter(lookback_days, force_full_chains, force_full_events) }}
    {% else %}
        select
            null::varchar as transaction_hash,
            null::number as event_index,
            null::varchar as artemis_chain_id,
            null::varchar as topic_0,
            null::number as indexed_topic_count,
            null::varchar as existing_pre_enrichment_hash,
            null::varchar as existing_final_hash
        where false
    {% endif %}
),

events as (
    -- Load events with date-based filtering
    -- Computes load_classification for observability (NOT used in WHERE clause)
    -- Three-tier filtering strategy:
    --   1. New chains → Full load (all historical data)
    --   2. Existing chains + New event signatures → Full load for those specific events
    --   3. Existing chains + Existing events → Incremental window (lookback_days)
    select
        e.block_number,
        e.block_timestamp,
        e.block_date,  -- Use block_date from unified layer for optimized joins and clustering
        e.transaction_hash,
        e.transaction_index,
        e.event_index,
        e.contract_address,
        e.topic_0,
        e.topics,
        e.topic_data,
        e.data,
        e.tx_to_address,  -- Transaction recipient address (for future investigations)
        e.tx_from_address,  -- Transaction sender address for USDT Issue/Redeem standardization
        e.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
        e.vm_type,
        e.source_system,
        e.ingested_at,
        e.source_row_hash,
        array_size(e.topics) - 1 as indexed_topic_count,
        -- OBSERVABILITY: Compute classification for monitoring (NOT used in filtering logic)
        case
            when ec.artemis_chain_id is null then 'NEW_CHAIN'
            when ees.topic_0 is null then 'NEW_EVENT'
            when fc.chain is not null then 'FORCED_CHAIN'
            {% if force_full_events|length > 0 %}
            when e.topic_0 in ({{ get_forced_event_topics_sql(force_full_events) }}) then 'FORCED_EVENT'
            {% endif %}
            else 'EXISTING'
        end as load_classification
    from {{ ref("fact_evm_events") }} e
    left join existing_chains ec
        on e.artemis_chain_id = ec.artemis_chain_id
    left join existing_event_signatures ees
        on e.topic_0 = ees.topic_0
        and array_size(e.topics) - 1 = ees.indexed_topic_count
        and e.artemis_chain_id = ees.artemis_chain_id
    left join forced_chains fc
        on e.chain = fc.chain
    where
        {% if not is_incremental() %}
            -- Full refresh: Load all data (no filtering)
            1=1
        {% else %}
            -- Incremental: Use date-based filter with forced chains/events
            {{ build_chain_event_date_cte_filter(lookback_days, force_full_chains, force_full_events, 'e') }}
        {% endif %}
),

events_with_dim_hash as (
    -- Stage 3: Join dimension and compute pre-enrichment hash (before UDF)
    -- This hash includes upstream data + dimension fields + UDF version, but NOT UDF output
    -- Allows filtering before expensive UDF calls in next stage
    select
        e.*,
        ed.event_name,
        ed.event_info,
        -- Compute pre-enrichment hash (upstream + dimension + UDF version, NO UDF output yet)
        md5(concat_ws('|',
            e.source_row_hash,  -- Upstream hash from fact_evm_events
            coalesce(ed.event_name, ''),  -- Dimension field
            coalesce(ed.event_info::varchar, ''),  -- Dimension field
            '{{ decode_udf_version }}'  -- UDF version - bump to force reprocessing
        )) as pre_enrichment_hash
    from events e
    -- INTENTIONAL INNER JOIN: Only process events with known signatures in dim_events_silver
    -- Unknown events are excluded from decoded_events by design
    -- To add new event types, first add them to dim_events_silver
    -- TODO: Replace hardcoded reference with dbt ref() once dim_events_silver is in dbt project
    inner join PC_DBT_DB.PROD.dim_events_silver ed
        on e.topic_0 = ed.topic_zero
        and e.indexed_topic_count = ed.indexed_topic_count
),

pre_filtered_events as (
    -- Stage 4: Pre-filter using cached pre-enrichment hash (BEFORE UDF)
    -- HASH-ONLY CHECK: No dependency on load_classification
    -- NULL hash = new data (from new chain, new event, or forced reprocessing)
    -- Non-NULL hash = check if changed
    select ewdh.*
    from events_with_dim_hash ewdh
    left join downstream_hashes dh
        on ewdh.transaction_hash = dh.transaction_hash
        and ewdh.event_index = dh.event_index
        and ewdh.artemis_chain_id = dh.artemis_chain_id
    where
        {% if not is_incremental() %}
            -- Full refresh: Include all events from events_with_dim_hash
            1=1
        {% else %}
            -- Incremental: Hash-only check (no load_classification)
            -- NULL = new data that needs processing
            -- Changed hash = upstream or dimension or UDF version updated
            dh.existing_pre_enrichment_hash is null
            or ewdh.pre_enrichment_hash != dh.existing_pre_enrichment_hash
        {% endif %}
),

decoded_events as (
    -- Stage 5: Call UDF on pre-filtered rows only (OPTIMIZED)
    -- Store pre_enrichment_hash and load_classification as physical columns
    -- UDF now operates on fewer rows compared to original implementation
    select
        e.block_number,
        e.block_timestamp,
        e.block_date,  -- Carry forward block_date for optimized joins and clustering
        e.transaction_hash,
        e.transaction_index,
        e.event_index,
        e.contract_address,
        e.topic_0,
        e.topics,
        e.topic_data,
        e.data,
        e.tx_to_address,  -- Transaction recipient address (for future investigations)
        e.tx_from_address,  -- Transaction sender address for USDT Issue/Redeem standardization
        e.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
        e.vm_type,
        e.source_system,
        e.ingested_at,
        e.source_row_hash as upstream_source_row_hash,  -- Preserve upstream hash for lineage
        e.indexed_topic_count,  -- Required for event-level awareness filtering
        e.event_name,  -- Event name for USDT Issue/Redeem standardization logic
        e.event_info,  -- Event info for decoding
        e.pre_enrichment_hash,  -- STORE as physical column (no recomputation needed)
        e.load_classification,  -- STORE for observability and monitoring (not used in filtering)
        -- Decode event log via UDF (ONLY for pre-filtered rows)
        pc_dbt_db.prod.decode_evm_event_log_v5(e.event_info, e.data, e.topics) as decoded_log_with_status,
        decoded_log_with_status[0] as decoded_log,
        decoded_log_with_status[1]::boolean as decoded_log_status,
        -- Compute final hash including UDF output
        -- Use stored pre_enrichment_hash instead of recomputing
        md5(concat_ws('|',
            e.pre_enrichment_hash,  -- Use stored hash (includes upstream + dimension + UDF version)
            coalesce(decoded_log_with_status[0]::varchar, ''),  -- Decoded log from UDF (detects UDF changes)
            coalesce(decoded_log_with_status[1]::varchar, '')  -- Decode status (detects decode success/failure changes)
        )) as source_row_hash  -- Final hash including UDF output (used for Stage 6 filtering)
    from pre_filtered_events e
),

filtered_decoded_events as (
    -- Stage 6: Final filter using cached final hash (detects UDF output changes)
    -- HASH-ONLY CHECK: No dependency on load_classification
    -- This catches cases where UDF output changed (e.g., UDF logic updated, decode behavior changed)
    -- Pre-enrichment hash (Stage 4) catches upstream + dimension changes
    -- This final hash catches UDF-specific changes
    select de.*
    from decoded_events de
    left join downstream_hashes dh
        on de.transaction_hash = dh.transaction_hash
        and de.event_index = dh.event_index
        and de.artemis_chain_id = dh.artemis_chain_id
    where
        {% if not is_incremental() %}
            -- Full refresh: Include all events from decoded_events
            1=1
        {% else %}
            -- Incremental: Hash-only check (no load_classification)
            -- NULL = new data that needs to be inserted
            -- Changed hash = UDF output changed
            dh.existing_final_hash is null
            or de.source_row_hash != dh.existing_final_hash
        {% endif %}
)

select
    *,
    -- Compute is_token_transfer using event_name (cleaner than hardcoded topic hashes)
    -- Includes standard ERC-20 Transfer events (with data check) and USDT Issue/Redeem events
    --
    -- TODO/FUTURE: This conditional logic could be handled by an enhanced dim_events table
    --   that standardizes token transfer detection across EVM (and eventually all VMs).
    --   The dimension table could include flags like is_token_transfer, requires_data_check, etc.
    --   This would centralize the logic and make it easier to maintain as new event types are discovered.
    (
        (event_name = 'Transfer' and data != '0x')  -- Standard Transfer events (filter out empty data)
        or event_name in ('Issue', 'Redeem')  -- USDT Issue/Redeem events (non-standard mint/burn)
    ) as is_token_transfer,
    -- OBSERVABILITY: Add metadata for monitoring and debugging
    current_timestamp() as processed_at,
    '{{ invocation_id }}' as dbt_invocation_id
from filtered_decoded_events
