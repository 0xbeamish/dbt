{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    snowflake_warehouse='NEXT_GEN_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],
    database="BRONZE",
    schema="OPTIMISM"
) }}

-- Bronze layer: Flipside-specific normalization for Optimism events
-- Inline approach: all logic visible, easy to copy for other chains


with raw_events as (
    select * from {{ ref("raw_optimism_events") }}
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
    where chain = 'optimism'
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
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
    c.chain,  -- Chain name for filtering
    c.vm_type,  -- Chain-defined VM type (evm, movevm, hypercore, etc.)
    -- Override pattern: Placeholder columns for decoded/enriched data
    -- Populated by tack-in files (genesis transfers) or silver joins (Goldsky tx enrichment)
    -- Used downstream in fact_evm_decoded_events to bypass UDF when override is present
    FALSE as has_override,
    NULL::varchar as override_event_type,
    NULL::variant as override_decoded_log,
    -- Metadata
    'flipside' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash for incremental efficiency (exclude metadata columns and unique key)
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
-- Reference: flipside/raw/raw_optimism_events.sql
-- Date-based incremental filter applied on source (raw_events CTE) for performance (works with timestamp columns)
-- Hash-based filter below handles change detection
from raw_events e
cross join chain_assignment c
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
