{% macro get_equity_data_with_latest(ticker) %}
with price_data as (
    select date as date, close as price, volume
    from {{ ref("fact_equities_price") }}
    where
        lower(ticker) = lower('{{ ticker }}')
        and date < dateadd(day, -1, to_date(sysdate()))
    union
    select to_date(sysdate()) as date, close as price, volume
    from {{ ref("fact_equities_realtime_price") }}
    where lower(ticker) = lower('{{ ticker }}')
)
, daily_returns as (
    select 
        date,
        price,
        volume,
        lag(price) over (order by date) as prev_price,
        ln(price / lag(price) over (order by date)) as daily_return
    from price_data
)
, rolling_volatility as (
    select
        date,
        price,
        volume,
        daily_return,
        -- Rolling 252-day (1 year) volatility
        stddev(daily_return) over (
            order by date 
            rows between 251 preceding and current row
        ) * sqrt(252) as l252_historical_volatility,
        -- Rolling 30-day volatility (annualized)
        stddev(daily_return) over (
            order by date 
            rows between 21 preceding and current row
        ) * sqrt(252) as l21d_historical_volatility,
        -- Count of observations in expanding window
        count(*) over (
            order by date 
            rows between unbounded preceding and current row
        ) as observations_all_time,
        -- Expanding average return (all time)
        stddev(daily_return) over (
            order by date 
            rows between unbounded preceding and current row
        ) * sqrt(252) as historical_volatility
    from daily_returns
    where daily_return is not null
    order by date desc
)
, data_spine as (
        SELECT
            ds.date
        FROM {{ ref('dim_date_spine') }} ds
        WHERE ds.date >= (select min(date) from price_data)
        and ds.date <= to_date(sysdate())
)
select 
    ds.date,
    lag(price) ignore nulls over (order by ds.date) as price,
    lag(volume) ignore nulls over (order by ds.date) as volume,
    lag(daily_return) ignore nulls over (order by ds.date) as daily_return,
    lag(l252_historical_volatility) ignore nulls over (order by ds.date) as l252_historical_volatility,
    lag(l21d_historical_volatility) ignore nulls over (order by ds.date) as l21d_historical_volatility,
    lag(observations_all_time) ignore nulls over (order by ds.date) as observations_all_time,
    lag(historical_volatility) ignore nulls over (order by ds.date) as all_time_historical_volatility,
    lag(l21d_historical_volatility) ignore nulls over (order by ds.date) as historical_volatility
from data_spine ds
left join rolling_volatility rv on ds.date = rv.date
{% endmacro %}
