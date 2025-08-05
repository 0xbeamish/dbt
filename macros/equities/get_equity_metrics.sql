{% macro get_equity_data_with_latest(ticker) %}
with price_data as (
    select date as date, close as price, volume
    from {{ ref("fact_equities_price") }}
    where
        lower(ticker) = lower('{{ ticker }}')
        and date < dateadd(day, -1, to_date(sysdate()))
    union
    select dateadd('day', -1, to_date(sysdate())) as date, close as price, volume
    from {{ ref("fact_equities_realtime_price") }}
    where lower(ticker) = lower('{{ ticker }}')
    union
    select to_date(sysdate()) as date, close as price, volume
    from {{ ref("fact_equities_realtime_price") }}
    where lower(ticker) = lower('{{ ticker }}')
),
data_spine as (
        SELECT
            ds.date
        FROM {{ ref('dim_date_spine') }} ds
        WHERE ds.date >= (select min(date) from price_data)
        and ds.date <= to_date(sysdate())
)
select 
    ds.date,
    lag(price) ignore nulls over (order by ds.date) as price,
    lag(volume) ignore nulls over (order by ds.date) as volume
from data_spine ds
left join price_data pd on ds.date = pd.date
{% endmacro %}
