{{config(materialized="table", snowflake_warehouse="SQUADS")}}

with
first_usdc_holdings as (
    select 
        squad_address
        , min(date) as first_usdc_date
    from {{ref("fact_squads_stablecoin_balances")}}
    where symbol = 'USDC'
    group by squad_address
)
, new_usdc_accounts_daily as (
    select 
        first_usdc_date as date
        , count(*) as new_usdc_accounts
    from first_usdc_holdings
    group by first_usdc_date
    order by first_usdc_date
)
, monthly_new_usdc_accounts as (
    select
        date_trunc(month, date) as month
        , sum(new_usdc_accounts) as new_usdc_accounts
    from new_usdc_accounts_daily
    group by 1
    order by 1
)
, monthly_usdc_accounts as (
    select 
        date_trunc(month, date) as month
        , count(distinct squad_address) as usdc_accounts
    from {{ref("fact_squads_stablecoin_balances")}}
    where symbol = 'USDC' and stablecoin_supply > 0
    group by 1
)
, 
last_day_monthly_supply as (
    select 
        date_trunc(month, date) as month
        , last_day(date) as last_day_of_month
        , sum(stablecoin_supply_native) as usdc_supply
    from {{ref("fact_squads_stablecoin_balances")}}
    where symbol = 'USDC'
        and date = last_day(date)  -- Only get data from the last day of each month
    group by 1, 2
)
, monthly_supply_growth as (
    select 
        month
        , last_day_of_month
        , usdc_supply
        , (usdc_supply - lag(usdc_supply) over (order by month)) as usdc_supply_growth
        , (usdc_supply - lag(usdc_supply) over (order by month)) / nullif(lag(usdc_supply) over (order by month), 0) as usdc_supply_growth_pct
    from last_day_monthly_supply
)
, converted_usdc_data as (
    select 
        date_trunc('month', block_timestamp) as month
        , sum(token_out_amount_native) as monthly_converted_usdc_supply
        , count(distinct account_address) as monthly_usdc_converting_accounts
    from {{ref("fact_squads_jupiter_trades")}}
    where token_out_address = 'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v'
    group by 1
    
)
, first_date_account_converted as (
    select 
        min(block_timestamp::date) as date
        , account_address
    from {{ref("fact_squads_jupiter_trades")}}
    where token_out_address = 'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v'
    group by account_address
)
, monthly_converting_accounts_data as (
    select 
        date_trunc('month', date) as month
        , count(distinct account_address) as monthly_new_usdc_converting_accounts
    from first_date_account_converted
    group by 1
)
, new_accounts_data as (
    select 
        date_trunc('month', block_timestamp::date) as month
        , count(distinct account_address) as monthly_new_accounts
    from {{ref("fact_squads_new_accounts")}}
    group by 1
)
select
    monthly_usdc_accounts.month as date
    , monthly_new_usdc_accounts.new_usdc_accounts as monthly_new_usdc_accounts
    , monthly_usdc_accounts.usdc_accounts as monthly_usdc_accounts
    , monthly_supply_growth.usdc_supply as monthly_usdc_supply
    , monthly_supply_growth.usdc_supply_growth as monthly_usdc_supply_growth
    , monthly_supply_growth.usdc_supply_growth_pct as monthly_usdc_supply_growth_pct
    , converted_usdc_data.monthly_converted_usdc_supply as monthly_converted_usdc_supply
    , converted_usdc_data.monthly_usdc_converting_accounts as monthly_usdc_converting_accounts
    , monthly_converting_accounts_data.monthly_new_usdc_converting_accounts as monthly_new_usdc_converting_accounts
    , new_accounts_data.monthly_new_accounts as monthly_new_accounts
from monthly_usdc_accounts
left join monthly_new_usdc_accounts using(month)
left join monthly_supply_growth using(month)
left join converted_usdc_data using(month)
left join monthly_converting_accounts_data using(month)
left join new_accounts_data using(month)





