{{
    config(
        materialized="incremental",
        unique_key=["date", "contract_address", "address"],
        snowflake_warehouse="PENDLE"
    )
}}

with base as (
    {{ forward_filled_balance_for_address('arbitrum', '0x1080808080f145b14228443212e62447C112ADaD') }}
)
select 
    date
    , chain
    , contract_address
    , symbol
    , address
    , balance_raw
    , balance_native
    , balance
    , price
from base
left join {{ ref('dim_coingecko_token_map') }} using (contract_address)