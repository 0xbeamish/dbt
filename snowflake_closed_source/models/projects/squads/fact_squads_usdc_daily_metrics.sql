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
, daily_usdc_accounts as (
    select 
        date
        , count(distinct squad_address) as usdc_accounts
    from {{ref("fact_squads_stablecoin_balances")}}
    where symbol = 'USDC' and stablecoin_supply > 0
    group by 1
)
, daily_usdc_supply as (
    select 
        date
        , sum(stablecoin_supply_native) as usdc_supply
    from {{ref("fact_squads_stablecoin_balances")}}
    where symbol = 'USDC'
    group by 1
)
, daily_supply_growth as (
    select 
        date
        , usdc_supply
        , (usdc_supply - lag(usdc_supply) over (order by date)) as usdc_supply_growth
        , (usdc_supply - lag(usdc_supply) over (order by date)) / nullif(lag(usdc_supply) over (order by date), 0) * 100 as usdc_supply_growth_pct
    from daily_usdc_supply
)
, stablecoins_supply_data as (
    select
        date
        , sum(stablecoin_supply) as stablecoin_total_supply
    from {{ref("fact_squads_stablecoin_balances")}}
    group by 1
)
, converted_usdc_data as (
    select 
        block_timestamp::date as date
        , sum(token_out_amount_native) as converted_usdc_supply
        , count(distinct account_address) as usdc_converting_accounts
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
, first_usdc_converting_accounts_data as (
    select 
        date
        , count(distinct account_address) as new_usdc_converting_accounts
    from first_date_account_converted
    group by 1
)
, new_accounts_data as (
    select 
        block_timestamp::date as date
        , count(distinct account_address) as new_accounts
    from {{ref("fact_squads_new_accounts")}}
    group by date
)
select
    daily_usdc_accounts.date
    , coalesce(new_usdc_accounts_daily.new_usdc_accounts, 0) as new_usdc_accounts
    , daily_usdc_accounts.usdc_accounts
    , daily_supply_growth.usdc_supply
    , daily_supply_growth.usdc_supply_growth
    , daily_supply_growth.usdc_supply_growth_pct
    , stablecoins_supply_data.stablecoin_total_supply
    , coalesce(converted_usdc_data.converted_usdc_supply, 0) as converted_usdc_supply
    , coalesce(converted_usdc_data.usdc_converting_accounts, 0) as usdc_converting_accounts
    , coalesce(first_usdc_converting_accounts_data.new_usdc_converting_accounts, 0) as new_usdc_converting_accounts
    , coalesce(new_accounts_data.new_accounts, 0) as new_accounts
from stablecoins_supply_data
left join daily_usdc_accounts using(date)
left join new_usdc_accounts_daily using(date)
left join daily_supply_growth using(date)
left join converted_usdc_data using(date)
left join first_usdc_converting_accounts_data using(date)
left join new_accounts_data using(date)
