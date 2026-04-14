{{
    config(
        materialized="table",
        snowflake_warehouse="SQUADS"
    )
}}

select 
    date
    , address as token_account
    , vault_address
    , squad_address
    , product
    , symbol
    , balance_native
    , chain
    , unique_id
from {{ref("fact_squads_forward_filled_squsd_balances")}}
inner join {{ref("dim_squad_token_accounts")}} on address = token_account