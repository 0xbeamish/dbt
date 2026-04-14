{{config(materialized="incremental",  unique_key=['transaction_hash', 'event_index'], snowflake_warehouse="SQUADS")}}

select
    block_timestamp
    , tx_hash as transaction_hash
    , index as event_index
    , to_address
    , from_address
    , contract_address
    , amount as amount_native
from {{ source("PROD", "fact_solana_stablecoin_transfers") }}
where contract_address = 'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v'
    and
        (
            to_address in (
                select vault_address from {{ref("dim_squads_address_tags")}}
            )
            or
            from_address in (
                select vault_address from  {{ref("dim_squads_address_tags")}}
            )
        )
    {% if is_incremental() %}
        and block_timestamp > (select max(block_timestamp) from {{ this }})
    {% endif %}
qualify row_number() over (partition by tx_hash, index order by block_timestamp desc) = 1
