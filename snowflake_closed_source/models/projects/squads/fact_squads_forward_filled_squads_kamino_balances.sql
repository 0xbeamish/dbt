{{config(
    materialized="table",
    snowflake_warehouse="BALANCES_XL"
)}}

select
    date
    , address
    , contract_address
    , symbol
    , balance_native
    , balance_native * conversion_rate as balance
    , chain
    , unique_id
from {{ref("fact_squads_forward_filled_kamino_balances")}}
left join {{ref("fact_squads_kamino_conversion_rate")}} using(date)
where lower(address)
in (
    select lower(token_account)
    from {{ref("dim_squad_token_accounts")}}
)
