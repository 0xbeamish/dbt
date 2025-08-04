{{
    config(
        materialized="table",
        snowflake_warehouse="MANTLE",
    )
}}


with mantle_total_supply as (
    select
        date
        , sum(balance_native) as balance_native
    from {{ ref('fact_mantle_eth_supply_from_balances') }}
    group by 1
)
, mantle_mnt_foundation_supply as (
    select
        date
        , sum(balance) as balance_native
    from {{ ref('fact_mantle_mnt_foundation_supply') }}
    group by 1
)
, mantle_eth_foundation_supply as (
    select
        date
        , sum(balance_native) as balance_native
    from {{ ref('fact_mantle_eth_foundation_supply') }}
    group by 1
)

select
    mantle_total_supply.date
    , mantle_total_supply.balance_native as max_supply_native
    , mantle_total_supply.balance_native as total_supply_native
    , coalesce(mantle_mnt_foundation_supply.balance_native, 0) as foundation_owned_mnt_supply
    , coalesce(mantle_eth_foundation_supply.balance_native, 0) as foundation_owned_eth_supply
    , coalesce(mantle_total_supply.balance_native, 0) - (coalesce(mantle_mnt_foundation_supply.balance_native, 0) + coalesce(mantle_eth_foundation_supply.balance_native, 0)) as issued_supply_native
    , coalesce(mantle_total_supply.balance_native, 0) - (coalesce(mantle_mnt_foundation_supply.balance_native, 0) + coalesce(mantle_eth_foundation_supply.balance_native, 0)) as circulating_supply_native
from mantle_total_supply
left join mantle_mnt_foundation_supply using(date)
left join mantle_eth_foundation_supply using(date)