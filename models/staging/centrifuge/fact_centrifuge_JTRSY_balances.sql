{{ config(materialized="table", snowflake_warehouse="CENTRIFUGE") }}

with 
ethereum as (
    {{ forward_filled_token_balances("ethereum", "0x8c213ee79581Ff4984583C6a801e5263418C4b86") }}
)
, base as (
    {{ forward_filled_balances_for_contract("base", "0x8c213ee79581Ff4984583C6a801e5263418C4b86") }}
)

, avalanche as (
    {{ forward_filled_token_balances("avalanche", "0xa5d465251fBCc907f5Dd6bB2145488DFC6a2627b") }}
)

, arbitrum as (
    {{ forward_filled_token_balances("arbitrum", "0x8c213ee79581Ff4984583C6a801e5263418C4b86") }}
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
from arbitrum