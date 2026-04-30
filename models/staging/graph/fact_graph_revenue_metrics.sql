
{{ config(materialized="table", snowflake_warehouse='GRAPH') }}

select
    block_timestamp::date as date,
    sum(amount_usd) as burns
from {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
where contract_address = lower('0xc944E90C64B2c07662A292be6244BDf05Cda44a7')
and from_address in (lower('0xf55041e37e12cd407ad00ce2910b8269b01263b9'), lower('0x8FE00a685Bcb3B2cc296ff6FfEaB10acA4CE1538'))
and to_address = lower('0x0000000000000000000000000000000000000000')
group by date

union all

select
    block_timestamp::date as date,
    sum(amount_usd) as burns
from {{ source("ARBITRUM_FLIPSIDE", "ez_token_transfers") }}
where contract_address = lower('0x9623063377AD1B27544C965cCd7342f7EA7e88C7')
and from_address in (lower('0x00669A4CF01450B64E8A2A20E9b1FCB71E61eF03'), lower('0x22d78fb4bc72e191C765807f8891B5e1785C8014'))
and to_address = lower('0x0000000000000000000000000000000000000000')
group by date