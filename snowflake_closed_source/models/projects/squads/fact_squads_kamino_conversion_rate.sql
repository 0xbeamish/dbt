{{config(materialized="table", snowflake_warehouse="SQUADS")}}

with
grouped_transfers as (
    select
    block_timestamp
    , transaction_hash
    , MAX(CASE WHEN contract_address = 'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v' THEN amount_native END) /
        NULLIF(MAX(CASE WHEN contract_address = 'DZDmictk59W6FywCTSWM1hYubawbaMJnCch74oiQYrJQ' THEN amount_native END), 0) as conversion_rate
    from {{ref("fact_squads_kamino_vault_usdc_transfers")}}
    group by 1, 2
)
, daily_rates as (
    select block_timestamp::date as date, avg(conversion_rate) as conversion_rate
    from grouped_transfers
    group by 1
)

, date_range as (
    select
        min(date) as min_date
        , current_date() as max_date
    from daily_rates
),

date_spine as (
    select
        dateadd(day, seq4(), (select min_date from date_range)) as date
    from table(generator(rowcount => 3650))  -- 10 years worth of dates
    where date <= to_date(sysdate())
),

rates_with_forward_fill as (
    select
        ds.date
        , dr.conversion_rate
    from date_spine ds
    left join daily_rates dr on ds.date = dr.date
)

select
    date
    , last_value(conversion_rate ignore nulls) over (order by date rows between unbounded preceding and current row) as conversion_rate
from rates_with_forward_fill
order by date
