{{
    config(
        materialized="table",
        snowflake_warehouse="FLUID"
    )
}}

{% set fluid_chains = ['arbitrum', 'base', 'ethereum', 'plasma', 'polygon'] %}

with prices as (
    {{ get_daily_token_prices_for_multiple_chains(fluid_chains) }}
)
select
    l.date
    , l.chain
    , borrow_rate
    , supply_rate
    , fee as fee_bps
    , supply_raw_interest
    , supply_interest_free
    , supply_exchange_price
    , borrow_raw_interest
    , borrow_interest_free
    , borrow_exchange_price
    , token_address as token_address
    , coalesce(p.symbol, p_native.symbol) as token_symbol
    , coalesce(p.price, p_native.price) as token_price
    , coalesce(p.decimals, p_native.decimals) as token_decimals
    , total_supply as total_supply_raw
    , total_supply / power(10, token_decimals) as total_supply_native
    , total_supply / power(10, token_decimals) * token_price as total_supply
    , total_borrow as total_borrow_raw
    , total_borrow / power(10, token_decimals) as total_borrow_native
    , total_borrow / power(10, token_decimals) * token_price as total_borrow
    , revenue
    , borrow_raw_interest / power(10, token_decimals) * token_price as borrow_interest_a
    , total_borrow * borrow_rate / power(10, token_decimals) * token_price as borrow_interest_b
    , scaling_factor
    , (borrow_raw_interest * borrow_exchange_price / pow(10, 18)) * 
    (borrow_rate / 10000.0) / 365 / pow(10, scaling_factor) as interest_fees
from 
    {{ ref("fact_fluid_raw_lending_data") }} l
left join prices p on l.chain = p.chain and lower(l.token_address) = lower(p.contract_address) and p.date = l.date
left join prices p_native on 
    l.chain = p_native.chain 
    and lower(l.token_address) = lower('0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE')
    and p_native.contract_address = '0x0000000000000000000000000000000000000000'
    and p_native.date = l.date
