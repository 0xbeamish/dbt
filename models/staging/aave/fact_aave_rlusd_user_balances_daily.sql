{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
    )
}}

with raw_balances as (
    select
        value:date::date as date
        , value:pool::string as pool
        , value:user_address::string as user_address
        , value:balance_raw::number(38, 0) as balance_raw
        , value:balance::float as balance
    from landing_database.prod_landing.raw_aave_rlusd_user_balances
    , lateral flatten(input => parse_json(source_json))
    where extraction_date = (
        select max(extraction_date)
        from landing_database.prod_landing.raw_aave_rlusd_user_balances
    )
)

select
    date
    , pool
    , user_address
    , balance_raw
    , balance
from raw_balances
where balance > 0
order by date, pool, user_address
