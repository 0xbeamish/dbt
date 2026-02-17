{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    snowflake_warehouse='NEXTGEN_GNOSIS_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_GNOSIS_SMALL', 'NEXTGEN_GNOSIS_XL')],
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    database="BRONZE",
    schema="GNOSIS",
    enabled=false,
) }}

-- Bronze layer: Flipside-specific normalization for Gnosis events
-- Inline approach: all logic visible, easy to copy for other chains


with raw_events as (
    select * from {{ ref("raw_gnosis_events") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id,
        chain,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("gold_chains_metadata") }}
    where chain = 'gnosis'
        and is_current = true
)

select
    -- Keep same schema as RAW, only perform renames (maintain column order from CSV)
    e.block_number,
    e.block_timestamp,
    e.block_timestamp::date as block_date,  -- OPTIMIZATION: Add block_date early for clustering and optimized joins
    e.tx_hash as transaction_hash,  -- Standardized naming: transaction_hash (matches transactions model)
    e.tx_position as transaction_index,  -- Standardized naming: transaction_index (matches transactions model)
    e.event_index,
    -- Address normalization: lowercase all address columns
    lower(e.contract_address) as contract_address,
    e.topics,
    e.topic_0,
    e.topic_1,
    e.topic_2,
    e.topic_3,
    e.data,
    e.event_removed,
    lower(e.origin_from_address) as tx_from_address,  -- Renamed from origin_from_address (Flipside provides in RAW)
    lower(e.origin_to_address) as tx_to_address,  -- Renamed from origin_to_address (Flipside provides in RAW)
    e.origin_function_signature,
    e.tx_succeeded,
    e.fact_event_logs_id,
    -- Topic data concatenation (standard EVM pattern) - computed column
    nullif(concat(
        coalesce(substring(e.topic_1, 3), ''),
        coalesce(substring(e.topic_2, 3), ''),
        coalesce(substring(e.topic_3, 3), '')
    ), '') as topic_data,
    -- Override pattern: Placeholder columns for decoded/enriched data
    -- Populated by tack-in files (genesis transfers) or silver joins (Goldsky tx enrichment)
    -- Used downstream in fact_evm_decoded_events to bypass UDF when override is present
    FALSE as has_override,
    NULL::varchar as override_event_type,
    NULL::variant as override_decoded_log,
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
    c.chain,  -- Chain name for filtering
    c.vm_type,  -- Chain-defined VM type (evm, movevm, hypercore, etc.)
    -- Metadata
    'flipside' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash for incremental efficiency (exclude metadata columns and unique key)
    --
    -- EXCLUDED (immutable blockchain data - never changes once event is emitted):
    --   - block_number (immutable - part of unique key context)
    --   - block_timestamp (immutable - block time never changes)
    --   - transaction_hash (unique key component)
    --   - event_index (unique key component)
    --   - transaction_index (immutable - position in block)
    --   - event_removed (immutable - historical fact about reorg status)
    --   - tx_succeeded (immutable - transaction success status)
    --   - origin_function_signature (immutable - from transaction, not event)
    --
    -- EXCLUDED (metadata/tracking columns):
    --   - ingested_at, updated_at, source_system, source_row_hash
    --   - fact_event_logs_id (source system internal ID)
    --   - block_date (computed from block_timestamp)
    --   - topic_data (computed from topic_1, topic_2, topic_3)
    --
    -- INCLUDED (mutable/correctable content fields):
    --   - contract_address (could be corrected if misidentified)
    --   - tx_from_address, tx_to_address (transaction addresses - could be corrected if misidentified)
    --   - topic_0 (event signature - could be corrected if misidentified)
    --   - topic_1, topic_2, topic_3 (individual indexed parameters - could be corrected)
    --   - data (non-indexed event parameters - could be corrected)
    --
    -- Note: We hash individual topic fields (topic_0, topic_1, topic_2, topic_3) instead of
    --       the topics VARIANT array to avoid VARIANT serialization inconsistencies.
    --       Individual topics are VARCHAR fields, making them more reliable for hashing.
    --
    -- Best Practice: Hash only fields that CAN change and represent actual event content.
    -- Immutable fields add noise without value since they never change for a given (transaction_hash, event_index).
    md5(concat_ws('|',
        coalesce(lower(e.contract_address), ''),
        coalesce(lower(e.origin_from_address), ''),
        coalesce(lower(e.origin_to_address), ''),
        coalesce(e.topic_0, ''),
        coalesce(e.topic_1, ''),
        coalesce(e.topic_2, ''),
        coalesce(e.topic_3, ''),
        coalesce(e.data, '')
    )) as source_row_hash
-- Reference: flipside/raw/raw_gnosis_events.sql
-- Date-based incremental filter applied on source (raw_events CTE) for performance (works with timestamp columns)
-- Hash-based filter below handles change detection
from raw_events e
cross join chain_assignment c
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
