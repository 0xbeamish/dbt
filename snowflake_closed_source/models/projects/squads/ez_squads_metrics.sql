{{
    config(
        materialized="table",
        snowflake_warehouse="SQUADS",
        database="squads",
        schema="core",
        alias="ez_metrics",
    )
}}

with
daily_metrics as (
    select 
        date
        , new_usdc_accounts
        , usdc_accounts
        , usdc_supply
        , usdc_supply_growth
        , usdc_supply_growth_pct
        , stablecoin_total_supply
        , converted_usdc_supply
        , usdc_converting_accounts
        , new_usdc_converting_accounts
        , new_accounts
    from {{ref("fact_squads_usdc_daily_metrics")}}
)
, monthly_metrics as (
    select 
        date
        , monthly_new_usdc_accounts
        , monthly_usdc_accounts
        , monthly_usdc_supply
        , monthly_usdc_supply_growth
        , monthly_usdc_supply_growth_pct
        , monthly_converted_usdc_supply
        , monthly_usdc_converting_accounts
        , monthly_new_usdc_converting_accounts
        , monthly_new_accounts
    from {{ref("fact_squads_usdc_monthly_metrics")}}
)
select 
    daily_metrics.date
    , daily_metrics.stablecoin_total_supply
    , daily_metrics.new_usdc_accounts
    , daily_metrics.new_accounts
    , daily_metrics.usdc_accounts
    , daily_metrics.usdc_supply
    , daily_metrics.usdc_supply_growth
    , daily_metrics.usdc_supply_growth_pct
    , daily_metrics.converted_usdc_supply
    , daily_metrics.usdc_converting_accounts
    , daily_metrics.new_usdc_converting_accounts
    , monthly_metrics.monthly_new_usdc_accounts
    , monthly_metrics.monthly_new_accounts
    , monthly_metrics.monthly_usdc_accounts
    , monthly_metrics.monthly_usdc_supply
    , monthly_metrics.monthly_usdc_supply_growth
    , monthly_metrics.monthly_usdc_supply_growth_pct
    , monthly_metrics.monthly_converted_usdc_supply
    , monthly_metrics.monthly_usdc_converting_accounts   
    , monthly_metrics.monthly_new_usdc_converting_accounts
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from daily_metrics
left join monthly_metrics using(date)
