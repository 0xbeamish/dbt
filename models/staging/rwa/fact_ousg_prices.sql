{{
    config(
        materialized="table",
        snowflake_warehouse="RWA",
    )
}}

select date(hour) as date, avg(price) as price from {{ source('ETHEREUM_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
where symbol = 'OUSG'
group by 1