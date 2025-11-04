{{ config(materialized="table", snowflake_warehouse="MEDIUM", unique_key=["market", "date", "mapped_instrument"]) }}

{% set tradfi_currencies = ['EUR', 'JPY', 'NGN', 'AUD', 'MXN', 'CZK', 'CHF', 'CAD', 'AED', 'ARS', 'TRY', 'ZAR', 'RON', 'RUB', 'GBP', 'UAH', 'SGD', 'COP', 'IDRT', 'BRL', 'BCH'] %}
{% set crypto_currencies = [
    {'symbol': 'BTC', 'coingecko_id': 'bitcoin'},
    {'symbol': 'ETH', 'coingecko_id': 'ethereum'},
    {'symbol': 'SOL', 'coingecko_id': 'solana'},
    {'symbol': 'DOT', 'coingecko_id': 'polkadot'},
    {'symbol': 'XRP', 'coingecko_id': 'ripple'},
    {'symbol': 'TRX', 'coingecko_id': 'tron'},
    {'symbol': 'BNB', 'coingecko_id': 'binancecoin'},
    {'symbol': 'DOGE', 'coingecko_id': 'dogecoin'},
    {'symbol': 'LTC', 'coingecko_id': 'litecoin'}
] %}

with
usd_prices as (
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
        , quote_volume as volume_usd
    from {{ ref("fact_centralized_exchange_ohlcv_cleaned") }}
    where quote like '%USD%' or quote = 'DAI'
    {% if is_incremental() %}
        and date > (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
)
{% for currency in tradfi_currencies %}
, {{ currency }}_prices as (
    {{ price_ohlcv_usd(currency) }}
)
{% endfor %}
{% for currency in crypto_currencies %}
, {{ currency.symbol }}_prices as (
    {{ price_ohlcv_usd_crypto(currency.symbol, currency.coingecko_id) }}
)
{% endfor %}

select date, market, mapped_instrument, base, quote, open, high, low, close, volume, volume_usd
from usd_prices
{% for currency in tradfi_currencies %}
    union all
    select date, market, mapped_instrument, base, quote, open, high, low, close, volume, volume_usd
    from {{ currency }}_prices
{% endfor %}
{% for currency in crypto_currencies %}
    union all
    select date, market, mapped_instrument, base, quote, open, high, low, close, volume, volume_usd
    from {{ currency.symbol }}_prices
{% endfor %}
