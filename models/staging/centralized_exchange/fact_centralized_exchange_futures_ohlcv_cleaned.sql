{{ config(materialized="incremental", unique_key=["market", "timestamp", "mapped_instrument"], snowflake_warehouse='MEDIUM', tags=["ai_agent_enabled"]) }}

select
    timestamp
    , timestamp::timestamp_ntz::date as date
    , market
    , instrument
    , mapped_instrument
    , index_underlying
    , quote_currency
    , settlement_currency
    , contract_currency
    , denomination_type
    , open
    , high
    , low
    , close
    , number_of_contracts
    , volume
    , quote_volume
    , volume_buy
    , quote_volume_buy
    , volume_sell
    , quote_volume_sell
    , volume_unknown
    , quote_volume_unknown
    , first_trade_timestamp
    , last_trade_timestamp
    , first_trade_price
    , high_trade_price
    , high_trade_timestamp
    , low_trade_price
    , low_trade_timestamp
    , last_trade_price
    , total_trades
    , total_trades_buy
    , total_trades_sell
    , total_trades_unknown
    , filename
    , _load_timestamp_utc
from {{ source("SNOWPIPE_DB", "fact_ccdata_futures_ohlcv_v2") }}
where market is not null and quote_currency is not null and mapped_instrument is not null
    and (
        (timestamp::timestamp::date <= '2022-01-15' and market <> 'okex')
        or timestamp::timestamp::date > '2022-01-15'
      )
{% if is_incremental() %}
    and _load_timestamp_utc > (select dateadd('day', -3, max(_load_timestamp_utc)) from {{ this }})
{% endif %}
qualify row_number() over (partition by market, timestamp, mapped_instrument order by _load_timestamp_utc desc) = 1
