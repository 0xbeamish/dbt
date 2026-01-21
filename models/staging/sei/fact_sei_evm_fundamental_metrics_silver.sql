{{
    config(
        materialized="incremental",
        unique_key="date",
    )
}}

with
min_date as (
    select min(convert_timezone('UTC', block_time)) as start_timestamp, from_hex as from_address
    from {{ source("sei_dune", "transactions") }}
    group by from_hex
),
new_users as (
    select
        date_trunc('day', start_timestamp)::date as start_date,
        count(distinct from_address) as evm_new_users
    from min_date
    group by 1
),
daa_txns as (
    select
        date_trunc('day', convert_timezone('UTC', block_time))::date as date,
        count(distinct hash_hex) as txns,
        count(distinct hash_hex) / 86400 as avg_tps,
        count(distinct from_hex) as daa
    from {{ source("sei_dune", "transactions") }}
    where date < date(sysdate()) and success = TRUE
    {% if is_incremental() %}
        and convert_timezone('UTC', block_time)::date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
    group by date
),
tx_fee as (
    select
        date_trunc('day', convert_timezone('UTC', block_time))::date as date
        , sum((gas_used * gas_price) + coalesce(max_priority_fee_per_gas, 0)) / 1e18 as gas
        from {{ source("sei_dune", "transactions") }}
    where date < date(sysdate())
    {% if is_incremental() %}
        and convert_timezone('UTC', block_time)::date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
    group by date
),
prices as ({{ get_coingecko_price_with_latest("sei-network") }})
select
    daa_txns.date
    , txns as evm_txns
    , daa as evm_daa
    , avg_tps as evm_avg_tps
    , gas as evm_gas
    , gas * price as evm_gas_usd
    , (daa - coalesce(evm_new_users, 0)) as evm_returning_users
    , evm_new_users
from daa_txns
left join new_users on daa_txns.date = new_users.start_date
left join tx_fee on daa_txns.date = tx_fee.date
left join prices on daa_txns.date = prices.date
where daa_txns.date < date(sysdate())
