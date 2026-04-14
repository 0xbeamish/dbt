{{ config(materialized='table', snowflake_warehouse='SQUADS') }}
select
    date
    , address
    , contract_address
    , symbol
    , balance_native
    , balance_native * conversion_rate as balance
    , chain
    , unique_id
from {{ref('fact_squads_forward_filled_pusd_balances')}}
left join {{ref("fact_lulo_conversion_rate")}} using(date)
where address in (
    select distinct account_address
    from {{ source('SOLANA_FLIPSIDE', 'fact_token_account_owners') }}
    where owner in (select lulo_account from {{ref('dim_squads_lulo_accounts')}})
)
