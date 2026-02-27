{{
    config(
        materialized="table",
        snowflake_warehouse="FIGURE_TECHNOLOGIES"
    )
}}

with raw_trades as (
    select
        created::date as date
        , symbol
        , quantity
        , price * quantity as trade_value_usd
    from {{ source('dlt_landing_figure_exchange_trades', 'raw_figure_exchange_trades') }}
    where price is not null
        and quantity is not null
)

select
    date
    , count(distinct symbol) as active_markets_count
    , sum(trade_value_usd) as trading_volume_usd
from raw_trades
where date is not null
group by date
order by date
