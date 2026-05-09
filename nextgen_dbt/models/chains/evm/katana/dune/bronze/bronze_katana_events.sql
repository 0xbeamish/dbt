{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    post_hook=["{{ set_clustering_key(['block_date']) }}"],
    snowflake_warehouse='NEXTGEN_KATANA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_KATANA_SMALL', 'NEXTGEN_KATANA_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="KATANA",
    group="katana"
) }}

-- Bronze layer: Dune-specific normalization for Katana events.
-- Schema alignment: Map Dune columns to standardized schema.
-- Transformations: LOWER(), CONVERT_TIMEZONE(), topics array construction.
-- DUNE SIMPLIFICATION: BLOCK_DATE, TX_FROM_HEX, TX_TO_HEX already in logs.

with raw_events as (
    select * from {{ ref("raw_katana_events") }}
    where {{ build_date_cte_filter(
        date_column='BLOCK_DATE',
        lookback_days=lookback_days
    ) }}
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'katana'
        and is_current = true
)

select
    -- Schema alignment: Map Dune columns to standardized schema
    re.BLOCK_NUMBER::number(38,0) as block_number,
    CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', re.BLOCK_TIME)::timestamp_ntz(9) as block_timestamp,
    re.BLOCK_DATE::date as block_date,  -- Dune provides BLOCK_DATE directly
    lower(re.TX_HASH_HEX)::varchar(16777216) as transaction_hash,  -- Standardized naming + address normalization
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
    -- Dune doesn't track reorgs, so event_removed is always false
    false::boolean as event_removed,
    -- DUNE SIMPLIFICATION: Transaction addresses already in logs
    lower(re.TX_FROM_HEX)::varchar(16777216) as tx_from_address,
    lower(re.TX_TO_HEX)::varchar(16777216) as tx_to_address,
    null::varchar(16777216) as origin_function_signature,  -- Dune doesn't provide in logs (not used in Core)
    null::boolean as tx_succeeded,  -- Dune doesn't provide in logs (not used in Core for events)
    -- Computed: topic_data (standard EVM pattern)
    nullif(concat(
        coalesce(substring(re.TOPIC1_HEX, 3), ''),
        coalesce(substring(re.TOPIC2_HEX, 3), ''),
        coalesce(substring(re.TOPIC3_HEX, 3), '')
    ), '') as topic_data,
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    -- Source unique ID: MD5 of natural composite key (transaction_hash, event_index) — Dune doesn't provide a dedicated event ID
    md5(concat(lower(re.TX_HASH_HEX), '|', re.INDEX::varchar)) as source_unique_id,
    -- Katana has no chain-specific event fields; column required by Bronze pattern
    null::variant as additional_chain_metadata,
    -- Metadata
    'dune' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash for incremental efficiency (excludes metadata columns and unique key).
    -- INCLUDED (mutable/correctable content fields):
    --   - contract_address (could be corrected if misidentified)
    --   - tx_from_address, tx_to_address (from Dune logs — could be corrected)
    --   - topic_0..3 (event signature + indexed params — could be corrected)
    --   - data (non-indexed event parameters — could be corrected)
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
from raw_events re
cross join chain_assignment c
