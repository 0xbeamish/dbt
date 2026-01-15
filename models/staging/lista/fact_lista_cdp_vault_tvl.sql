{{
    config(
        materialized="incremental",
        snowflake_warehouse="LISTA",
        unique_key='unique_id'
    )
}}

-- Calculates TVL for Lista CDP Vaults using labeled addresses
-- Uses forward_filled_address_balances macro to get token balances for all Lista CDP vault addresses on BSC

WITH all_address_balances AS (
    {{ forward_filled_address_balances('bsc', 'listadao', 'pool') }}
)
SELECT
    date
    , contract_address
    , symbol
    , address
    , balance_raw
    , balance_native
    , price
    , balance
    , artemis_application_id
    , type
    , chain
    , unique_id
FROM all_address_balances
where address <> '0xfd5840cd36d94d7229439859c0112a4185bc0255' -- VUSDT: not sure why but data for this address is always VERY negative, filter it out.