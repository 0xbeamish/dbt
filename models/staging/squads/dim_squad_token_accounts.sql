{{config(materialized="table")}}

select distinct
    vault_address
    , program_id
    , product
    , tao.account_address as token_account
from {{ref("dim_squads_address_tags")}}
left join solana_flipside.core.fact_token_account_owners tao on vault_address = owner
