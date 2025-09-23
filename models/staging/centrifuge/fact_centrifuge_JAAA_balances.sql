{{ config(materialized="table", snowflake_warehouse="CENTRIFUGE") }}

with 
ethereum as (
    {{ forward_filled_balances_for_contract("ethereum", "0x5a0f93d040de44e78f251b03c43be9cf317dcf64") }}
)
, base as (
    {{ forward_filled_balances_for_contract("base", "0x5a0f93d040de44e78f251b03c43be9cf317dcf64") }}
)

, avalanche as (
    {{ forward_filled_token_balances("avalanche", "0x58f93d6b1ef2f44ec379cb975657c132cbed3b6b") }}
)

select 
    date
    , contract_address
    , address
    , balance_raw
    , balance_native
    , price
    , balance
    , chain
    , unique_id
from ethereum
union
select 
    date
    , contract_address
    , address
    , balance_raw
    , balance_native
    , price
    , balance
    , chain
    , unique_id
from base
union 
select 
    date
    , contract_address
    , address
    , balance_raw
    , balance_native
    , price
    , balance
    , chain
    , unique_id
from avalanche