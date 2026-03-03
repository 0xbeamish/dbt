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
    full_refresh=var("allow_full_refresh_chains", false),
    snowflake_warehouse='NEXTGEN_SONIC_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_SONIC_SMALL', 'NEXTGEN_SONIC_XL')],
    database="BRONZE",
    schema="SONIC",
    group="sonic"
) }}

-- Bronze layer: Dune-specific normalization for Sonic events
-- Schema alignment: Map Dune columns to standardized schema
-- Transformations: LOWER(), CONVERT_TIMEZONE(), topics array construction
-- DUNE SIMPLIFICATION: BLOCK_DATE, TX_FROM_HEX, TX_TO_HEX already in logs!
-- Identical to Kaia events (Sonic logs schema matches Kaia exactly)


with raw_events as (
    select * from {{ ref("raw_sonic_events") }}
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
    where chain = 'sonic'
        and is_current = true
)

select
    -- Schema alignment: Map Dune columns to standardized schema
    re.BLOCK_NUMBER::number(38,0) as block_number,
    CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', re.BLOCK_TIME)::timestamp_ntz(9) as block_timestamp,
    re.BLOCK_DATE::date as block_date,
    lower(re.TX_HASH_HEX)::varchar(16777216) as transaction_hash,
    re.TX_INDEX::number(38,0) as transaction_index,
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
    false::boolean as event_removed,  -- NULL-pad: Dune doesn't track reorgs, hardcode false
    -- DUNE SIMPLIFICATION: Transaction addresses already in logs!
    lower(re.TX_FROM_HEX)::varchar(16777216) as tx_from_address,
    lower(re.TX_TO_HEX)::varchar(16777216) as tx_to_address,
    null::varchar(16777216) as origin_function_signature,  -- NULL-pad: Dune doesn't provide in logs
    null::boolean as tx_succeeded,  -- NULL-pad: Dune doesn't provide in logs
    -- Computed: topic_data (standard EVM pattern)
    nullif(concat(
        coalesce(substring(re.TOPIC1_HEX, 3), ''),  -- Remove '0x' prefix
        coalesce(substring(re.TOPIC2_HEX, 3), ''),
        coalesce(substring(re.TOPIC3_HEX, 3), '')
    ), '') as topic_data,
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    -- Source unique ID: Dune doesn't provide a dedicated event ID like Flipside's fact_event_logs_id.
    -- Use MD5 hash of the natural composite key (transaction_hash, event_index) for a stable unique identifier.
    md5(concat(lower(re.TX_HASH_HEX), '|', re.INDEX::varchar)) as source_unique_id,
    null::variant as additional_chain_metadata,  -- NULL: Sonic has no chain-specific event fields
    -- Metadata
    'dune' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash for incremental efficiency (exclude metadata columns and unique key)
    md5(concat_ws('|',
        coalesce(lower(re.CONTRACT_ADDRESS_HEX), ''),
        coalesce(lower(re.TX_FROM_HEX), ''),
        coalesce(lower(re.TX_TO_HEX), ''),
        coalesce(re.TOPIC0_HEX, ''),
        coalesce(re.TOPIC1_HEX, ''),
        coalesce(re.TOPIC2_HEX, ''),
        coalesce(re.TOPIC3_HEX, ''),
        coalesce(re.DATA_HEX, '')
    )) as source_row_hash
-- Reference: dune/raw/raw_sonic_events.sql
-- Timestamp filter applied on source (raw_events CTE) for performance
-- Hash-based filter below handles change detection
from raw_events re
cross join chain_assignment c
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
