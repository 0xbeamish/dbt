{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_MONAD_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_MONAD_SMALL', 'NEXTGEN_MONAD_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="MONAD",
    group="monad"
) }}

-- Bronze layer: Dune-specific normalization for Monad events
-- Schema alignment: Map Dune columns to standardized schema
-- Transformations: LOWER(), CONVERT_TIMEZONE(), topics array construction
-- DUNE SIMPLIFICATION: BLOCK_DATE, TX_FROM_HEX, TX_TO_HEX already in logs!


with raw_events as (
    select * from {{ ref("raw_monad_events") }}
    -- Use BLOCK_DATE (DATE column) - easier and computed upstream
    where {{ build_date_cte_filter(
        date_column='BLOCK_DATE',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id,
        chain,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("gold_chains_metadata") }}
    where chain = 'monad'
        and is_current = true
)

select
    -- Schema alignment: Map Dune columns to standardized schema
    re.BLOCK_NUMBER::number(38,0) as block_number,
    CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', re.BLOCK_TIME)::timestamp_ntz(9) as block_timestamp,
    re.BLOCK_DATE::date as block_date,  -- Dune provides BLOCK_DATE directly (no computation needed)
    lower(re.TX_HASH_HEX)::varchar(16777216) as transaction_hash,  -- Standardized naming + address normalization
    re.TX_INDEX::number(38,0) as transaction_index,  -- Standardized naming
    re.INDEX::number(38,0) as event_index,
    -- Address normalization: lowercase contract address
    lower(re.CONTRACT_ADDRESS_HEX)::varchar(16777216) as contract_address,
    -- Construct topics array from individual topic columns (computed in Bronze)
    ARRAY_COMPACT(ARRAY_CONSTRUCT(
        re.TOPIC0_HEX,
        re.TOPIC1_HEX,
        re.TOPIC2_HEX,
        re.TOPIC3_HEX
    ))::variant as topics,
    re.TOPIC0_HEX::varchar(16777216) as topic_0,
    re.TOPIC1_HEX::varchar(16777216) as topic_1,
    re.TOPIC2_HEX::varchar(16777216) as topic_2,
    re.TOPIC3_HEX::varchar(16777216) as topic_3,
    re.DATA_HEX::varchar(16777216) as data,
    -- Dune doesn't track reorgs, so event_removed is always false
    false::boolean as event_removed,
    -- DUNE SIMPLIFICATION: Transaction addresses already in logs!
    lower(re.TX_FROM_HEX)::varchar(16777216) as tx_from_address,  -- From Dune logs (no join needed in Silver)
    lower(re.TX_TO_HEX)::varchar(16777216) as tx_to_address,  -- From Dune logs (no join needed in Silver)
    null::varchar(16777216) as origin_function_signature,  -- Dune doesn't provide in logs (not used in Core)
    null::boolean as tx_succeeded,  -- Dune doesn't provide in logs (not used in Core for events)
    -- Computed: topic_data (standard EVM pattern)
    nullif(concat(
        coalesce(substring(re.TOPIC1_HEX, 3), ''),  -- Remove '0x' prefix; fallback to empty string when topic is NULL (topics are sparse)
        coalesce(substring(re.TOPIC2_HEX, 3), ''),  -- Remove '0x' prefix; fallback to empty string when topic is NULL (topics are sparse)
        coalesce(substring(re.TOPIC3_HEX, 3), '')   -- Remove '0x' prefix; fallback to empty string when topic is NULL (topics are sparse)
    ), '') as topic_data,
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
    c.chain,  -- Chain name for filtering
    c.vm_type,  -- Chain-defined VM type (evm, movevm, hypercore, etc.)
    -- Source unique ID: Dune doesn't provide a dedicated event ID like Flipside's fact_event_logs_id.
    -- Use MD5 hash of the natural composite key (transaction_hash, event_index) for a stable unique identifier.
    md5(concat(lower(re.TX_HASH_HEX), '|', re.INDEX::varchar)) as source_unique_id,
    -- Monad L2 has no chain-specific event fields; column required by Bronze pattern
    null::variant as additional_chain_metadata,
    -- Metadata
    'dune' as source_system,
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
    --
    -- EXCLUDED (metadata/tracking columns):
    --   - ingested_at, updated_at, source_system, source_row_hash
    --   - block_date (computed from Dune's BLOCK_DATE column)
    --   - topic_data (computed from topic_1, topic_2, topic_3)
    --   - origin_function_signature (always NULL - not provided by Dune)
    --   - tx_succeeded (always NULL - not provided by Dune, not used in Core for events)
    --
    -- INCLUDED (mutable/correctable content fields):
    --   - contract_address (could be corrected if misidentified)
    --   - tx_from_address, tx_to_address (from Dune logs - could be corrected if misidentified)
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
        coalesce(lower(re.CONTRACT_ADDRESS_HEX), ''),  -- contract_address; fallback to empty string when NULL (defensive)
        coalesce(lower(re.TX_FROM_HEX), ''),  -- tx_from_address (from Dune logs); fallback to empty string when NULL (defensive)
        coalesce(lower(re.TX_TO_HEX), ''),  -- tx_to_address (from Dune logs); fallback to empty string when NULL (contract creation txns have no to_address)
        coalesce(re.TOPIC0_HEX, ''),  -- topic_0; fallback to empty string when NULL (anonymous events have no topic0)
        coalesce(re.TOPIC1_HEX, ''),  -- topic_1; fallback to empty string when NULL (topics are sparse)
        coalesce(re.TOPIC2_HEX, ''),  -- topic_2; fallback to empty string when NULL (topics are sparse)
        coalesce(re.TOPIC3_HEX, ''),  -- topic_3; fallback to empty string when NULL (topics are sparse)
        coalesce(re.DATA_HEX, '')  -- data; fallback to empty string when NULL (some events have no non-indexed params)
    )) as source_row_hash
-- Reference: dune/raw/raw_monad_events.sql
-- Timestamp filter applied on source (raw_events CTE) for performance
-- Hash-based filter below handles change detection
from raw_events re
cross join chain_assignment c
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
