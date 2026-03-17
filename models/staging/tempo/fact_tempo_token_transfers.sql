{{ config(
    materialized="incremental",
    snowflake_warehouse=var('tempo_warehouse', 'NEXTGEN_TEMPO_SMALL'),
    unique_key=["transaction_hash", "event_index"]
) }}

select
    block_timestamp
    , block_number
    , transaction_hash
    , transaction_index
    , event_index
    , lower(contract_address) as contract_address
    , lower(sender) as from_address
    , lower(recipient) as to_address
    , additional_chain_metadata:decoded_event_data:decoded_log:value::number as amount_raw
    , amount_raw / 1e6 as amount_native
    , amount_raw / 1e6 as amount
    , null as price
from {{ source("BRONZE_TEMPO", "FACT_TIP20_TRANSFERS") }}
where 1=1
{% if is_incremental() %}
    and block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
{% endif %}
