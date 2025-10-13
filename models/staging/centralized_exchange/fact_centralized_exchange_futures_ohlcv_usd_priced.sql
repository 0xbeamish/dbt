{{ config(materialized="table", snowflake_warehouse="MEDIUM", unique_key=["market", "date", "mapped_instrument"]) }}

with
usd_prices as (
    select 
        date
        , market
        , mapped_instrument
        , index_underlying as base
        , quote_currency as quote
        , open
        , high
        , low
        , close
        , quote_volume as volume
        , quote_volume as volume_usd
    from {{ ref("fact_centralized_exchange_futures_ohlcv_cleaned") }}
    where quote like '%USD%'
    {% if is_incremental() %}
        and date > (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
)

, btc_prices as (
    with prices as (
        {{ get_coingecko_price_with_latest('bitcoin') }}
    )
    select
        date
        , market
        , mapped_instrument
        , index_underlying as base
        , quote_currency as quote
        , open
        , high
        , low
        , close
        , quote_volume as volume
        , quote_volume * prices.price as volume_usd
    from {{ ref("fact_centralized_exchange_futures_ohlcv_cleaned") }}
    left join prices using(date)
    where quote like '%BTC%'
    {% if is_incremental() %}
        and date > (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
)

select date, market, mapped_instrument, base, quote, open, high, low, close, volume, volume_usd
from usd_prices
union all
select date, market, mapped_instrument, base, quote, open, high, low, close, volume, volume_usd
from btc_prices
