{#
  Intrinio-backed fallback for tickers not yet covered by GOLD_EQUITIES (Massive).
  Matches the interface of get_equity_data_with_latest exactly (same output columns).
  TODO: once Massive pipeline has the ticker, remove use_intrinio_fallback=true from the calling model.
#}
{% macro get_intrinio_equity_data_with_latest(ticker) %}
with price_data as (
    select date, adj_close as price, coalesce(adj_volume, 0) * adj_close as volume
    from {{ ref('fact_equities_price') }}
    where lower(ticker) = lower('{{ ticker }}')
    and date <= dateadd(day, -1, to_date(sysdate()))
    union all
    select to_date(sysdate()) as date, adj_close as price, coalesce(volume, 0) * adj_close as volume
    from {{ ref('fact_equities_realtime_price') }}
    where lower(ticker) = lower('{{ ticker }}')
)
, date_spine as (
    select ds.date
    from {{ ref('dim_date_spine') }} ds
    where ds.date between (select min(date) from price_data) and to_date(sysdate())
    and dayofweek(ds.date) not in (0, 6)
)
, price_ff as (
    select
        s.date,
        last_value(r.price ignore nulls) over (order by s.date rows between unbounded preceding and current row) as price,
        r.volume
    from date_spine s
    left join price_data r using (date)
)
, daily_returns as (
    select
        date,
        price,
        volume,
        ln(nullif(price, 0) / nullif(lag(price) over (order by date), 0)) as daily_return
    from price_ff
)
, rolling_volatility as (
    select
        date,
        price,
        volume,
        daily_return,
        stddev(daily_return) over (
            order by date rows between 251 preceding and current row
        ) * sqrt(252) as l252_historical_volatility,
        stddev(daily_return) over (
            order by date rows between 21 preceding and current row
        ) * sqrt(252) as l21d_historical_volatility,
        count(*) over (
            order by date rows between unbounded preceding and current row
        ) as observations_all_time,
        stddev(daily_return) over (
            order by date rows between unbounded preceding and current row
        ) * sqrt(252) as historical_volatility
    from daily_returns
    where daily_return is not null
    order by date desc
)
select
    ds.date,
    price,
    volume,
    daily_return,
    last_value(l252_historical_volatility) ignore nulls over (order by rv.date rows between unbounded preceding and current row) as l252_historical_volatility,
    last_value(l21d_historical_volatility) ignore nulls over (order by rv.date rows between unbounded preceding and current row) as l21d_historical_volatility,
    last_value(observations_all_time) ignore nulls over (order by rv.date rows between unbounded preceding and current row) as observations_all_time,
    last_value(historical_volatility) ignore nulls over (order by rv.date rows between unbounded preceding and current row) as all_time_historical_volatility,
    last_value(l21d_historical_volatility) ignore nulls over (order by rv.date rows between unbounded preceding and current row) as historical_volatility
from date_spine ds
left join rolling_volatility rv on ds.date = rv.date
{% endmacro %}


{% macro get_equity_data_with_latest(ticker) %}
with price_data as (
    select date as date, close as price, volume
    from {{ source("GOLD_EQUITIES", "GOLD_EQUITIES_PRICE_HISTORICAL_DATA") }}
    where
        lower(ticker) = lower('{{ ticker }}')
        and date <= dateadd(day, -1, to_date(sysdate()))
    union
    select to_date(sysdate()) as date, day_close as price, day_volume as volume
    from {{ source("GOLD_EQUITIES", "GOLD_EQUITIES_PRICE_SNAPSHOT_DATA") }}
    where lower(ticker) = lower('{{ ticker }}')
)
,  date_spine as (
    select ds.date
    from {{ ref('dim_date_spine') }} ds
    where ds.date between (select min(date) from price_data) and to_date(sysdate())
    and dayofweek(ds.date) not in (0, 6)  -- Exclude Saturday (6) and Sunday (0)
)

, price_ff as (
    select
        s.date,
        last_value(r.price ignore nulls) over (order by s.date rows between unbounded preceding and current row) as price,
        volume
    from date_spine s
    left join price_data r using (date)
)
, daily_returns as (
    select 
        date,
        price,
        volume,
        ln(nullif(price, 0) / nullif(lag(price) over (order by date), 0)) as daily_return
    from price_ff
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
select 
    ds.date,
    price,
    volume * price as volume,
    daily_return,
    last_value(l252_historical_volatility) ignore nulls over (order by rv.date rows between unbounded preceding and current row) as l252_historical_volatility,
    last_value(l21d_historical_volatility) ignore nulls over (order by rv.date rows between unbounded preceding and current row) as l21d_historical_volatility,
    last_value(observations_all_time) ignore nulls over (order by rv.date rows between unbounded preceding and current row) as observations_all_time,
    last_value(historical_volatility) ignore nulls over (order by rv.date rows between unbounded preceding and current row) as all_time_historical_volatility,
    last_value(l21d_historical_volatility) ignore nulls over (order by rv.date rows between unbounded preceding and current row) as historical_volatility
from date_spine ds
left join rolling_volatility rv on ds.date = rv.date
{% endmacro %}
