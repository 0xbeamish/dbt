{{ config(materialized="table", snowflake_warehouse='ETHERFI') }}

with manual_data as (
    select
        date,
        core_contributors,
        investors,
        binance_launch_pool,
        airdrop_1,
        liquidity,
        treasury,
        total
    from {{source('MANUAL_STATIC_TABLES', 'etherfi_daily_supply_data')}}
    where date > '2021-04-21'
)
, onchain_treasury_data as (
    select
        date,
        sum(balance_native) as treasury_native
    from {{ref('fact_etherfi_treasury_balances')}}
    where date > '2021-04-21'
    and contract_address = '0xfe0c30065b384f05761f15d0cc899d4f9f9cc0eb' 
    group by date
)
select
    otd.date,
    md.core_contributors,
    md.investors,
    md.binance_launch_pool,
    md.airdrop_1,
    md.liquidity,
    md.treasury,
    md.total,
    otd.treasury_native,
    552100000 as insider_allocation_native,
    coalesce(md.core_contributors, 0) + coalesce(md.investors, 0) as daily_insider_unlocked_native,
    sum(coalesce(md.core_contributors, 0) + coalesce(md.investors, 0)) over (order by otd.date) as insider_unlocked_native,
    insider_allocation_native - insider_unlocked_native as insider_locked_native,
    216000000 as treasury_allocation,

    1000000000 as max_supply_native,
    1000000000 as total_supply_native,
    max_supply_native - treasury_native as outstanding_supply_native,
    outstanding_supply_native - insider_locked_native as circulating_supply_native

from onchain_treasury_data otd
left join manual_data md on otd.date = md.date
WHERE otd.date > '2024-07-29' -- Supply data is very unstable before this date
order by otd.date
