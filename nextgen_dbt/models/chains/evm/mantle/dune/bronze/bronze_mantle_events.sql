{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    post_hook=["{{ set_clustering_key(['block_date']) }}"],
    snowflake_warehouse='NEXTGEN_MANTLE_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_MANTLE_SMALL', 'NEXTGEN_MANTLE_2XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="MANTLE",
    group="mantle"
) }}

-- Bronze layer: Dune-specific normalization for Mantle events
-- Schema alignment: Map Dune columns to standardized schema
-- Transformations: LOWER(), CONVERT_TIMEZONE(), topics array construction
-- DUNE SIMPLIFICATION: BLOCK_DATE, TX_FROM_HEX, TX_TO_HEX already in logs

with raw_events as (
    select * from {{ ref("raw_mantle_events") }}
    where {{ build_date_cte_filter(
        date_column='BLOCK_DATE',
        lookback_days=lookback_days
    ) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'mantle'
        and is_current = true
)

select
    re.BLOCK_NUMBER::number(38,0) as block_number,
    CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', re.BLOCK_TIME)::timestamp_ntz(9) as block_timestamp,
    re.BLOCK_DATE::date as block_date,
    lower(re.TX_HASH_HEX)::varchar(16777216) as transaction_hash,
    re.TX_INDEX::number(38,0) as transaction_index,
    re.INDEX::number(38,0) as event_index,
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
    lower(re.TX_FROM_HEX)::varchar(16777216) as tx_from_address,
    lower(re.TX_TO_HEX)::varchar(16777216) as tx_to_address,
    null::varchar(16777216) as origin_function_signature,  -- Dune doesn't provide in logs
    null::boolean as tx_succeeded,  -- Dune doesn't provide in logs
    nullif(concat(
        coalesce(substring(re.TOPIC1_HEX, 3), ''),
        coalesce(substring(re.TOPIC2_HEX, 3), ''),
        coalesce(substring(re.TOPIC3_HEX, 3), '')
    ), '') as topic_data,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    md5(concat(lower(re.TX_HASH_HEX), '|', re.INDEX::varchar)) as source_unique_id,
    -- Mantle L2 has no chain-specific event fields; column required by Bronze pattern
    null::variant as additional_chain_metadata,
    'dune' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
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
