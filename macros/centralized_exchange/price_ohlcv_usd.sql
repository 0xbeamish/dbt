{% macro price_ohlcv_usd_crypto(symbol, coingecko_id) %}
with prices as (
    {{ get_coingecko_price_with_latest(coingecko_id) }}
)
, exchange_data as (
    select 
        date
        , market
        , mapped_instrument
        , base
        , quote
        , open
        , high
        , low
        , close
        , quote_volume
    from {{ ref("fact_centralized_exchange_ohlcv_cleaned") }}
    where quote = '{{symbol}}'
    {% if is_incremental() %}
        and date > (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
)
select 
    date
    , market
    , mapped_instrument
    , base
    , quote
    , open
    , high
    , low
    , close
    , quote_volume as volume
    , quote_volume * prices.price as volume_usd
from exchange_data
left join prices using(date)
{% endmacro %}

{% macro price_ohlcv_usd(currency) %}
with prices as (
    select date, close as price
    from {{ ref("fact_forex_prices") }}
    where currency_pair_name = '{{currency}}/USD'
)
, exchange_data as (
    select 
        date
        , market
        , mapped_instrument
        , base
        , quote
        , open
        , high
        , low
        , close
        , quote_volume
    from {{ ref("fact_centralized_exchange_ohlcv_cleaned") }}
    where quote like '%{{currency}}%'
    {% if is_incremental() %}
        and date > (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
)
select 
    date
    , market
    , mapped_instrument
    , base
    , quote
    , open
    , high
    , low
    , close
    , quote_volume as volume
    , quote_volume * prices.price as volume_usd
from exchange_data
left join prices using(date)
{% endmacro %}