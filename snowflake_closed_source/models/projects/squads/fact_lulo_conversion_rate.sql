{{config(materialized="table", snowflake_warehouse="SQUADS")}}

with daily_rates as (
    select
        block_timestamp::date as date
        , MAX(block_timestamp) as latest_block_timestamp
        , MAX(CASE WHEN contract_address = 'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v' THEN amount_native END) /
            NULLIF(MAX(CASE WHEN contract_address = 'DGuwEKWqapDjicWinSk8GaPx35pn5vvXAjXyd8rAwE4u' THEN amount_native END), 0) as conversion_rate
    from {{ref("fact_lulo_init_transfers")}}
    group by 1
),

date_range as (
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
        , dr.latest_block_timestamp
    from date_spine ds
    left join daily_rates dr on ds.date = dr.date
)

select
    date
    , last_value(conversion_rate ignore nulls) over (order by date rows between unbounded preceding and current row) as conversion_rate
    , last_value(latest_block_timestamp ignore nulls) over (order by date rows between unbounded preceding and current row) as latest_block_timestamp
from rates_with_forward_fill
order by date
