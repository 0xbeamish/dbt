{{
    config(
        materialized="incremental",
        unique_key="date",
        incremental_strategy="merge",
        snowflake_warehouse="LIDO",
        database="lido",
        schema="raw",
        alias="fact_ldo_buybacks",
    )
}}

with ldo_transfers as (
    select
        block_timestamp::date as date
        , sum(coalesce(amount, 0)) as buybacks_native
    from {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
    where lower(to_address) = lower('0x87D93d9B2C672bf9c9642d853a8682546a5012B5') -- Lido Growth Committee LOL multisig (https://etherscan.io/address/0x87D93d9B2C672bf9c9642d853a8682546a5012B5)
        and lower(contract_address) = lower('0x5a98fcbea516cf06857215779fd812ca3bef1b32') -- LDO token
        and block_timestamp::date >= '2026-04-15' -- First buyback batch (https://research.lido.fi/t/dynamic-buyback-program-for-ldo/10494)
        {% if is_incremental() %}
            and block_timestamp::date > (select dateadd(day, -3, max(date)) from {{ this }})
        {% endif %}
    group by 1
)
, ldo_price as (
    {{ get_coingecko_metrics('lido-dao') }}
)
select
    ldo_transfers.date
    , ldo_transfers.buybacks_native
    , ldo_transfers.buybacks_native * coalesce(ldo_price.price, 0) as buybacks
from ldo_transfers
left join ldo_price
    on ldo_transfers.date = ldo_price.date
