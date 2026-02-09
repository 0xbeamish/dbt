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
    snowflake_warehouse='NEXTGEN_WORLDCHAIN_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_WORLDCHAIN_SMALL', 'NEXTGEN_WORLDCHAIN_XL')],
    database="BRONZE",
    schema="WORLDCHAIN"
) }}

-- Bronze layer: Goldsky-specific normalization for World Chain events
-- Goldsky provides topics as comma-separated string, need to parse into array
-- Schema alignment: Map Goldsky columns to standardized schema


with raw_events as (
    select * from {{ ref("raw_worldchain_events") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
    -- Gets 1=1 or input date filter depending on incremental strategy and lookback_days
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id,
        chain,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("gold_chains_metadata") }}
    where chain = 'worldchain'
        and is_current = true
),

events_with_hash as (
    select
    -- Schema alignment: Map Goldsky columns to standardized schema
    re.block_number::number(38,0) as block_number,
    re.block_timestamp::timestamp_ntz as block_timestamp,
    re.block_timestamp::date as block_date,  -- OPTIMIZATION: Add block_date early for clustering and optimized joins
    lower(re.transaction_hash)::varchar(16777216) as transaction_hash,  -- Standardized naming + address normalization
    re.transaction_index::number(38,0) as transaction_index,  -- Standardized naming
    re.log_index::number(38,0) as event_index,  -- Standardized naming: event_index (matches transactions model)
    -- Address normalization: lowercase contract address
    lower(re.contract_address)::varchar(16777216) as contract_address,
    -- Construct topics array from comma-separated string (Goldsky provides topics as comma-separated list)
    -- Split by comma, filter out empty strings, construct array
    SPLIT(re.topics, ',')::variant as topics,
    -- Extract individual topics (first 4 topics, padded with null if not present)
    nullif(split_part(re.topics, ',', 1), '')::varchar(16777216) as topic_0,
    nullif(split_part(re.topics, ',', 2), '')::varchar(16777216) as topic_1,
    nullif(split_part(re.topics, ',', 3), '')::varchar(16777216) as topic_2,
    nullif(split_part(re.topics, ',', 4), '')::varchar(16777216) as topic_3,
    re.data::varchar(16777216) as data,
    -- Goldsky doesn't track reorgs, so event_removed is always false
    false::boolean as event_removed,
    -- Computed: topic_data (standard EVM pattern) - concatenate topic_1, topic_2, topic_3 (remove 0x prefix)
    nullif(concat(
        coalesce(substring(nullif(split_part(re.topics, ',', 2), ''), 3), ''),  -- Remove '0x' prefix from topic_1
        coalesce(substring(nullif(split_part(re.topics, ',', 3), ''), 3), ''),
        coalesce(substring(nullif(split_part(re.topics, ',', 4), ''), 3), '')
    ), '') as topic_data,
    -- Schema alignment: Null columns for fields Goldsky doesn't provide
    null::varchar(16777216) as origin_function_signature,  -- Goldsky doesn't provide
    null::boolean as tx_succeeded,  -- Goldsky doesn't provide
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
    'goldsky' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash: Hash only mutable/correctable fields for change detection
    -- Excluded: Immutable blockchain data (block/tx/event identifiers, timestamps, event_removed), metadata (ingested_at, updated_at, computed fields)
    -- Included: Mutable content (contract_address, individual topics 0-3, data). Hash individual topic fields instead of VARIANT array for consistency.
    md5(concat_ws('|',
        coalesce(lower(re.contract_address), ''),
        coalesce(nullif(split_part(re.topics, ',', 1), ''), ''),
        coalesce(nullif(split_part(re.topics, ',', 2), ''), ''),
        coalesce(nullif(split_part(re.topics, ',', 3), ''), ''),
        coalesce(nullif(split_part(re.topics, ',', 4), ''), ''),
        coalesce(re.data, '')
    )) as source_row_hash
-- Reference: goldsky/raw/raw_worldchain_events.sql
-- Date-based incremental filter applied on source (raw_events CTE) for performance
-- Hash-based filter below handles change detection
from raw_events re
cross join chain_assignment c
)

select * from events_with_hash
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
