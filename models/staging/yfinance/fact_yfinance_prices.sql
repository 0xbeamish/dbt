{{ config(
    materialized='table',
    snowflake_warehouse='COMMON'
) }}

with historical_json_data as (
    select
        parse_json(source_json) as source_json
        , extraction_date
from {{ source('PROD_LANDING', 'raw_historical_yfinance_price') }}
)
, historical_data as (
    select
        source_json:"ticker"::string as ticker
        , source_json:"date"::date as date
        , max_by(source_json:"close"::float, extraction_date) as close
        , max_by(source_json:"high"::float, extraction_date) as high
        , max_by(source_json:"low"::float, extraction_date) as low
        , max_by(source_json:"open"::float, extraction_date) as open
        , max_by(source_json:"volume"::float, extraction_date) as volume
    from historical_json_data
    group by ticker, date
)
, realtime_json_data as (
    select
        parse_json(source_json) as source_json
        , extraction_date
    from {{ source('PROD_LANDING', 'raw_realtime_yfinance_price') }}
)
, realtime_data as (
    select
        source_json:"ticker"::string as ticker
        , source_json:"date"::date as date
        , max_by(source_json:"close"::float, extraction_date) as close
        , max_by(source_json:"high"::float, extraction_date) as high
        , max_by(source_json:"low"::float, extraction_date) as low
        , max_by(source_json:"open"::float, extraction_date) as open
        , max_by(source_json:"volume"::float, extraction_date) as volume
    from realtime_json_data
    group by ticker, date
    order by date desc
)

select
    coalesce(hd.ticker, rd.ticker) as ticker
    , coalesce(hd.date, rd.date) as date
    , coalesce(hd.close, rd.close) as close
    , coalesce(hd.high, rd.high) as high
    , coalesce(hd.low, rd.low) as low
    , coalesce(hd.open, rd.open) as open
    , coalesce(hd.volume, rd.volume) as volume
from historical_data hd
full outer join realtime_data rd using (ticker, date)
