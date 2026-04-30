{{
    config(
        materialized="table",
        snowflake_warehouse='PUMPFUN'
    )
}}

with market_address as (
    select 
        account_address 
    from {{ source('SOLANA_FLIPSIDE', 'fact_token_account_owners') }}
    where lower(owner) = lower('pAMMBay6oceH9fJKBRHGP5D4bD4sWpmSwMn52FMfXEA') -- pump.fun AMM
)
select 
    distinct(account_address) 
from {{ source('SOLANA_FLIPSIDE', 'fact_token_account_owners') }}
where lower(owner) in (select lower(account_address) from market_address)