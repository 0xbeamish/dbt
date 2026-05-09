{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["version", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_timestamp')
    ],
    merge_exclude_columns=["version", "event_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_APTOS_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_APTOS_MEDIUM', 'NEXTGEN_APTOS_2XL')],
    database="RAW",
    schema="APTOS"
) }}

{# RAW layer: Extract all columns AS-IS from APTOS_FLIPSIDE.CORE.FACT_EVENTS
   - Largest fact (~16.5B rows) — natural PK (VERSION, EVENT_INDEX)
   - EVENT_TYPE is the fully-qualified Move type (0x<addr>::<module>::<Event>)
   - EVENT_ADDRESS / EVENT_MODULE / EVENT_RESOURCE are decomposed at source
   - EVENT_DATA is VARIANT — already parsed from Move BCS
   - No topic_0 equivalent; decoded_events layer is skipped per hard rules
   - Filter BLOCK_TIMESTAMP >= '2022-10-01' (epoch-0 sentinels)
#}

with source_data as (
    select
        block_number::number(38,0) as block_number,
        block_timestamp::timestamp_ntz as block_timestamp,
        version::number(38,0) as version,
        tx_hash::varchar as tx_hash,
        success::boolean as success,
        tx_type::varchar as tx_type,
        payload_function::varchar as payload_function,
        event_index::number(38,0) as event_index,
        event_type::varchar as event_type,
        event_address::varchar as event_address,
        event_module::varchar as event_module,
        event_resource::varchar as event_resource,
        event_data::variant as event_data,
        account_address::varchar as account_address,
        creation_number::number(38,0) as creation_number,
        sequence_number::number(38,0) as sequence_number,
        fact_events_id::varchar as fact_events_id,
        inserted_timestamp::timestamp_ntz as inserted_timestamp,
        modified_timestamp::timestamp_ntz as modified_timestamp,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("APTOS_FLIPSIDE", "FACT_EVENTS") }}
    where block_timestamp >= '2022-10-01'
)

select *
from source_data
where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}
