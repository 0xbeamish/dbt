{{ config(materialized="incremental", unique_key="date") }}

with
    min_date as (
        select min(convert_timezone('UTC', block_time)) as start_timestamp, from_hex as from_address
        from {{ source("sei_dune", "transactions") }} as t
        group by from_address
    ),
    new_users as (
        select
            count(distinct from_address) as wasm_new_users,
            date_trunc('day', start_timestamp)::date as start_date
        from min_date
        group by start_date
    ),
    sei_raw_data as (
        select
            trunc(convert_timezone('UTC', block_time), 'day')::date as date,
            hash_hex,
            from_hex,
            (gas_used * gas_price) + coalesce(max_priority_fee_per_gas, 0) as tx_fee
        from {{ source("sei_dune", "transactions") }}
        where
            date < to_date(sysdate())
            {% if is_incremental() %}
                and convert_timezone('UTC', block_time) >= (select dateadd('day', -3, max(date)) from {{ this }})
            {% endif %}

    ),
    daily as (
        select
            date,
            count(DISTINCT hash_hex) as txns,
            count(distinct from_hex) as daa,
            sum(tx_fee) as gas,
            count(DISTINCT hash_hex) / 86400 as avg_tps
        from sei_raw_data
        group by date
    ),
    prices as ({{ get_coingecko_price_with_latest("sei-network") }})
select
    daily.date
    , 'sei' as chain
    , avg_tps as wasm_avg_tps
    , txns as wasm_txns
    , daa as wasm_daa
    , gas as wasm_gas
    , gas * price as wasm_gas_usd
    , 0 as wasm_revenue
    , (daa - wasm_new_users) as wasm_returning_users
    , wasm_new_users
from daily
left join prices on daily.date = prices.date
left join new_users on daily.date = new_users.start_date
where
daily.date < date(sysdate())
order by date
