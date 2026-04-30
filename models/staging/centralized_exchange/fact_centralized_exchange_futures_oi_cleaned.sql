{{ config(materialized="incremental", unique_key=["market", "timestamp", "mapped_instrument"], snowflake_warehouse='MEDIUM') }}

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
    , open_settlement
    , open_mark_price
    , open_quote
    , high_settlement
    , high_settlement_mark_price
    , high_mark_price
    , high_mark_price_settlement
    , high_quote
    , high_quote_mark_price
    , low_settlement
    , low_mark_price
    , low_mark_price_settlement
    , low_quote
    , low_quote_mark_price
    , close_settlement
    , close_mark_price
    , close_quote
    , first_message_timestamp
    , first_message_settlement
    , first_message_mark_price
    , first_message_quote
    , high_message_settlement
    , high_message_settlement_mark_price
    , high_message_settlement_timestamp
    , high_message_mark_price
    , high_message_mark_price_settlement
    , high_message_mark_price_timestamp
    , high_message_quote
    , high_message_quote_mark_price
    , high_message_quote_timestamp
    , low_message_settlement
    , low_message_settlement_mark_price
    , low_message_settlement_timestamp
    , low_message_mark_price
    , low_message_mark_price_settlement
    , low_message_mark_price_timestamp
    , low_message_quote
    , low_message_quote_mark_price
    , low_message_quote_timestamp
    , last_message_timestamp
    , last_message_settlement
    , last_message_mark_price
    , last_message_quote
    , total_open_interest_updates
    , filename
    , _load_timestamp_utc
from {{ source("SNOWPIPE_DB", "fact_ccdata_futuresoi_ohlcv_v2") }}
where market is not null and quote_currency is not null and mapped_instrument is not null
    and (
        (timestamp::timestamp::date <= '2022-01-15' and market <> 'okex')
        or timestamp::timestamp::date > '2022-01-15'
      )
      and date > '2022-07-10'
{% if is_incremental() %}
    and _load_timestamp_utc > (select dateadd('day', -3, max(_load_timestamp_utc)) from {{ this }})
{% endif %}
qualify row_number() over (partition by market, timestamp, mapped_instrument order by _load_timestamp_utc desc) = 1
