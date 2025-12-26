{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    snowflake_warehouse="NEXT_GEN_XL",
    tags=["realtime"],
    database="BRONZE",
    schema="KAIA"
) }}

-- Bronze layer: Dune-specific normalization for Kaia events
-- Schema alignment: Map Dune columns to standardized schema
-- Transformations: LOWER(), CONVERT_TIMEZONE(), topics array construction
-- DUNE SIMPLIFICATION: BLOCK_DATE, TX_FROM_HEX, TX_TO_HEX already in logs!

with raw_events as (
    select * from {{ ref("raw_kaia_events") }}
    where {{ date_based_incremental_filter(date_column='BLOCK_TIME', lookback_days=3) }}
),

raw_transactions as (
    -- Join to get origin_function_signature and tx_succeeded
    -- Note: tx_from_address and tx_to_address are already in raw_events (from Dune logs)
    select
        HASH_HEX,
        BLOCK_NUMBER,
        -- Extract function signature from DATA_HEX (first 4 bytes = 0x + 8 hex chars)
        case
            when length(DATA_HEX) >= 10 then substring(DATA_HEX, 1, 10)
            else null
        end::varchar(16777216) as origin_function_signature,
        SUCCESS as tx_succeeded
    from {{ ref("raw_kaia_transactions") }}
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("dim_chains") }}
    where chain = 'kaia'
        and is_current = true
)

select
    -- Schema alignment: Map Dune columns to standardized schema
    re.BLOCK_NUMBER::number(38,0) as block_number,
    CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', re.BLOCK_TIME)::timestamp_ntz(9) as block_timestamp,
    re.BLOCK_DATE::date as block_date,  -- ✅ Dune provides BLOCK_DATE directly (no computation needed)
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
    -- Address normalization: lowercase origin addresses
    lower(re.TX_FROM_HEX)::varchar(16777216) as origin_from_address,
    lower(re.TX_TO_HEX)::varchar(16777216) as origin_to_address,
    -- ✅ DUNE SIMPLIFICATION: Transaction addresses already in logs! Map for Bronze/Silver use
    lower(re.TX_FROM_HEX)::varchar(16777216) as tx_from_address,  -- ✅ Already in logs! No join needed in Silver
    lower(re.TX_TO_HEX)::varchar(16777216) as tx_to_address,  -- ✅ Already in logs! No join needed in Silver
    -- Join to transactions for missing fields
    coalesce(t.origin_function_signature, null)::varchar(16777216) as origin_function_signature,
    coalesce(t.tx_succeeded, null)::boolean as tx_succeeded,
    -- Computed: topic_data (standard EVM pattern)
    nullif(concat(
        coalesce(substring(re.TOPIC1_HEX, 3), ''),  -- Remove '0x' prefix
        coalesce(substring(re.TOPIC2_HEX, 3), ''),
        coalesce(substring(re.TOPIC3_HEX, 3), '')
    ), '') as topic_data,
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
    c.vm_type,  -- Chain-defined VM type (evm, movevm, hypercore, etc.)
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
    --   - tx_succeeded (immutable - transaction success status)
    --   - origin_function_signature (immutable - from transaction, not event)
    --
    -- EXCLUDED (metadata/tracking columns):
    --   - ingested_at, updated_at, source_system, source_row_hash
    --   - block_date (computed from Dune's BLOCK_DATE column)
    --   - topic_data (computed from topic_1, topic_2, topic_3)
    --
    -- INCLUDED (mutable/correctable content fields):
    --   - contract_address (could be corrected if misidentified)
    --   - origin_from_address, origin_to_address (transaction origin addresses - could be corrected if misidentified)
    --   - tx_from_address, tx_to_address (✅ Include since Dune provides them! - could be corrected if misidentified)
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
        coalesce(lower(re.CONTRACT_ADDRESS_HEX), ''),
        coalesce(lower(re.TX_FROM_HEX), ''),  -- origin_from_address
        coalesce(lower(re.TX_TO_HEX), ''),  -- origin_to_address
        coalesce(lower(re.TX_FROM_HEX), ''),  -- ✅ tx_from_address (Dune provides it!)
        coalesce(lower(re.TX_TO_HEX), ''),  -- ✅ tx_to_address (Dune provides it!)
        coalesce(re.TOPIC0_HEX, ''),
        coalesce(re.TOPIC1_HEX, ''),
        coalesce(re.TOPIC2_HEX, ''),
        coalesce(re.TOPIC3_HEX, ''),
        coalesce(re.DATA_HEX, '')
    )) as source_row_hash
-- Reference: dune/raw/raw_kaia_events.sql
-- Timestamp filter applied on source (raw_events CTE) for performance
-- Hash-based filter below handles change detection
from raw_events re
left join raw_transactions t
    on lower(re.TX_HASH_HEX) = lower(t.HASH_HEX)
    and re.BLOCK_NUMBER = t.BLOCK_NUMBER
cross join chain_assignment c
where {{ hash_based_incremental_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash') }}

