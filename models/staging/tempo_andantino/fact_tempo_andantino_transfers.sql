{{
    config(
        materialized="incremental",
        snowflake_warehouse="TEMPO_ANDANTINO",
        unique_key=["transaction_hash", "event_index", "trace_index"]
    )
}}

--Choosing not to use the transfers macro because it's not supported for Tempo Andantino as there are no traces and thus no native transfers.

select
    block_timestamp
    , block_number
    , transaction_hash
    , transaction_index
    , -1 as trace_index
    , event_index
    , contract_address
    , from_address
    , to_address
    , amount_raw
    , amount_native
    , amount
    , price
from {{ref('fact_tempo_andantino_token_transfers')}}
{% if is_incremental() %}
    where block_timestamp >= (select max(block_timestamp) from {{ this }})
    and contract_address <> 'eip155:{{chain_agnostic_id}}:native'
{% endif %}