{{config(materialized="incremental",  unique_key=['transaction_hash', 'event_index'], snowflake_warehouse="SQUADS")}}

select
    block_timestamp
    , transaction_hash
    , event_index
    , to_address
    , from_address
    , contract_address
    , amount_native
from {{ref("fact_squads_usdc_token_transfers")}}
where transaction_hash in (select transaction_hash from {{ref("fact_kamino_vault_token_transfer")}})
{% if is_incremental() %}
    and block_timestamp > (select max(block_timestamp) from {{ this }})
{% endif %}
union all
select
    block_timestamp
    , transaction_hash
    , event_index
    , to_address
    , from_address
    , contract_address
    , amount_native
from {{ref("fact_kamino_vault_token_transfer")}}
{% if is_incremental() %}
    where block_timestamp > (select max(block_timestamp) from {{ this }})
{% endif %}
