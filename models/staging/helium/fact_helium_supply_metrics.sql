{{ config(materialized="table", snowflake_warehouse='HELIUM') }}

with date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date between (select min(date) from {{ ref("fact_helium_daily_supply_data") }}) and to_date(sysdate())- 1
)
, hnt_burns as (
    select 
        date, 
        SUM(COALESCE(hnt_burned, 0)) OVER (ORDER BY date ROWS UNBOUNDED PRECEDING) AS cumulative_burns_native
    from {{ ref("fact_helium_token_burns") }}
)
, historic_daily_emissions as (
    select 
        date,
        emissions_native_to_total
    from {{ ref("fact_helium_gross_emissions") }}
    where date < '2023-08-01'
)

, emissions as (
    select 
        date, 
        emissions_native,
        SUM(COALESCE(emissions_native, 0)) OVER (ORDER BY date ROWS UNBOUNDED PRECEDING) AS cumulative_emissions_native,
        SUM(COALESCE(premine_unlocks_native, 0)) OVER (ORDER BY date ROWS UNBOUNDED PRECEDING) AS cumulative_premine_unlocks_native
    from {{ ref("fact_helium_daily_supply_data") }}
)
, mints_and_burns as (
    select
        date,
        cumulative_hnt_mints,
        cumulative_hnt_burns
    from {{ ref("fact_helium_mints_and_burns") }}
)
, foundation_balance_1 as (
    select
        date,
        sum(hnt_balance) as hnt_balance
    from {{ ref("fact_helium_addresses") }}
    where owner = 'AguTdjmW5SkhepT9qsKsj29SEqiVKsJchsap6Kma9i98'
    group by date
)

, foundation_balance_2 as (
    select
        date,
        sum(hnt_balance) as hnt_balance
    from {{ ref("fact_helium_addresses") }}
    where owner = '73zsmmqCXjvHHhNSib26Y8p3jYiH3UUuyKv71RJDnctW'
    group by date
)

, locked_supply_balance as (
    select
        date,
        sum(hnt_balance) as hnt_balance
    from {{ ref("fact_helium_addresses") }}
    where account_category = 'locked'
    group by date
)
, helium_vault_authority_balance as (
    select
        date,
        sum(hnt_balance) as hnt_balance
    from {{ ref("fact_helium_addresses") }}
    where account_category = 'helium_vault_authority'
    group by date
)


SELECT
    date_spine.date,
    240000000 as initial_supply_native,
    223000000 as max_supply_native,
    144965395.76407244 as inital_solana_hnt_supply,
    mints_and_burns.cumulative_hnt_mints as hnt_mints,
    mints_and_burns.cumulative_hnt_burns as hnt_burns,
    inital_solana_hnt_supply + hnt_mints - hnt_burns as total_supply_native,
    foundation_balance_1.hnt_balance as foundation_balance_1,
    foundation_balance_2.hnt_balance as foundation_balance_2,
    locked_supply_balance.hnt_balance as locked_supply_balance,
    helium_vault_authority_balance.hnt_balance as helium_vault_authority_balance,
    total_supply_native - foundation_balance_1 - foundation_balance_2 - helium_vault_authority_balance as outstanding_supply_native,
    outstanding_supply_native - locked_supply_balance as circulating_supply_native
FROM date_spine
LEFT JOIN hnt_burns USING(date)
LEFT JOIN emissions USING(date)
LEFT JOIN mints_and_burns USING(date)
LEFT JOIN historic_daily_emissions USING(date)
LEFT JOIN foundation_balance_1 USING(date)
LEFT JOIN foundation_balance_2 USING(date)
LEFT JOIN locked_supply_balance USING(date)
LEFT JOIN helium_vault_authority_balance USING(date)


