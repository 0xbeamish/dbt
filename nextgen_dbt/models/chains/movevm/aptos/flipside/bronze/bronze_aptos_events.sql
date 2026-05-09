{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    snowflake_warehouse='NEXTGEN_APTOS_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_APTOS_MEDIUM', 'NEXTGEN_APTOS_2XL')],
    database="BRONZE",
    schema="APTOS"
) }}

{# Bronze layer: Normalize Flipside Aptos events to movevm gold schema
   - event_type = fully-qualified Move type (0x<addr>::<module>::<Event>)
   - event_address / event_module / event_resource decomposed at source — pass through
   - event_data is VARIANT — already parsed from Move BCS, pass through
   - account_address lowercased at Bronze (hex)
   - Delete+insert partitioned by block_date; row-level uniqueness is (version, event_index)
#}

with raw_events as (
    select * from {{ ref("raw_aptos_events") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'aptos'
        and is_current = true
)

select
    re.block_number::number(38,0) as block_number,
    re.block_timestamp::timestamp_ntz as block_timestamp,
    re.block_timestamp::date as block_date,
    re.tx_hash::varchar as transaction_hash,
    re.version::number(38,0) as transaction_index,
    re.event_index::number(38,0) as event_index,
    re.event_type::varchar as event_type,
    lower(re.event_address)::varchar as event_address,
    re.event_module::varchar as event_module,
    re.event_resource::varchar as event_resource,
    re.event_data::variant as event_data,
    lower(re.account_address)::varchar as account_address,
    re.success::boolean as tx_succeeded,
    object_construct(
        'tx_type', re.tx_type,
        'payload_function', re.payload_function,
        'creation_number', re.creation_number,
        'sequence_number', re.sequence_number,
        'fact_events_id', re.fact_events_id,
        'modified_timestamp', re.modified_timestamp
    )::variant as additional_chain_metadata,
    ca.artemis_chain_id::varchar as artemis_chain_id,
    ca.chain::varchar as chain,
    ca.vm_type::varchar as vm_type,
    'flipside'::varchar as source_system,
    re.ingested_at::timestamp_ntz as ingested_at,
    md5(
        coalesce(re.version::varchar, '') || '|' ||
        coalesce(re.event_index::varchar, '') || '|' ||
        coalesce(re.event_type, '') || '|' ||
        coalesce(re.success::varchar, '')
    )::varchar as source_row_hash
from raw_events re
cross join chain_assignment ca
