{{ config(materialized="table", snowflake_warehouse="MEDIUM", unique_key=["market", "date", "mapped_instrument"]) }}

{% set tradfi_currencies = [
    {'symbol': 'EUR', 'yahoo_ticker': 'EURUSD=X'},
    {'symbol': 'AUD', 'yahoo_ticker': 'AUDUSD=X'},
    {'symbol': 'GBP', 'yahoo_ticker': 'GBPUSD=X'},
    {'symbol': 'SGD', 'yahoo_ticker': 'SGDUSD=X'},
    {'symbol': 'JPY', 'yahoo_ticker': 'JPYUSD=X'},
    {'symbol': 'NGN', 'yahoo_ticker': 'NGNUSD=X'},
    {'symbol': 'MXN', 'yahoo_ticker': 'MXNUSD=X'},
    {'symbol': 'CZK', 'yahoo_ticker': 'CZKUSD=X'},
    {'symbol': 'CHF', 'yahoo_ticker': 'CHFUSD=X'},
    {'symbol': 'CAD', 'yahoo_ticker': 'CADUSD=X'},
    {'symbol': 'AED', 'yahoo_ticker': 'AEDUSD=X'},
    {'symbol': 'ARS', 'yahoo_ticker': 'ARSUSD=X'},
    {'symbol': 'TRY', 'yahoo_ticker': 'TRYUSD=X'},
    {'symbol': 'ZAR', 'yahoo_ticker': 'ZARUSD=X'},
    {'symbol': 'RON', 'yahoo_ticker': 'RONUSD=X'},
    {'symbol': 'RUB', 'yahoo_ticker': 'RUBUSD=X'},
    {'symbol': 'UAH', 'yahoo_ticker': 'UAHUSD=X'},
    {'symbol': 'COP', 'yahoo_ticker': 'COPUSD=X'},
    {'symbol': 'BRL', 'yahoo_ticker': 'BRLUSD=X'}
] %}
{% set crypto_currencies = [
    {'symbol': 'BTC', 'coingecko_id': 'bitcoin'},
    {'symbol': 'ETH', 'coingecko_id': 'ethereum'},
    {'symbol': 'SOL', 'coingecko_id': 'solana'},
    {'symbol': 'DOT', 'coingecko_id': 'polkadot'},
    {'symbol': 'XRP', 'coingecko_id': 'ripple'},
    {'symbol': 'TRX', 'coingecko_id': 'tron'},
    {'symbol': 'BNB', 'coingecko_id': 'binancecoin'},
    {'symbol': 'DOGE', 'coingecko_id': 'dogecoin'},
    {'symbol': 'LTC', 'coingecko_id': 'litecoin'},
    {'symbol': 'BCH', 'coingecko_id': 'bitcoin-cash'},
    {'symbol': 'IDRT', 'coingecko_id': 'rupiah-token'}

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
, {{ currency.symbol }}_prices as (
    {{ price_ohlcv_usd(currency.symbol, currency.yahoo_ticker) }}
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
    from {{ currency.symbol }}_prices
{% endfor %}
{% for currency in crypto_currencies %}
    union all
    select date, market, mapped_instrument, base, quote, open, high, low, close, volume, volume_usd
    from {{ currency.symbol }}_prices
{% endfor %}
