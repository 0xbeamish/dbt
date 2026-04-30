{{ config(materialized="table", snowflake_warehouse='EQUITIES_XS') }}
select 
    source_json:"security_id"::string as ticker
    , max_by(source_json:"adj_close"::float, extraction_date) as adj_close
    , max_by(source_json:"adj_factor"::float, extraction_date) as adj_factor
    , max_by(source_json:"adj_high"::float, extraction_date) as adj_high
    , max_by(source_json:"adj_low"::float, extraction_date) as adj_low
    , max_by(source_json:"adj_open"::float, extraction_date) as adj_open
    , max_by(source_json:"adj_volume"::float, extraction_date) as adj_volume
    , max_by(source_json:"close"::float, extraction_date) as close
    , max_by(source_json:"ex_dividend"::float, extraction_date) as ex_dividend
    , max_by(source_json:"high"::float, extraction_date) as high
    , max_by(source_json:"low"::float, extraction_date) as low
    , max_by(source_json:"open"::float, extraction_date) as open
    , max_by(source_json:"split_ratio"::float, extraction_date) as split_ratio
    , max_by(source_json:"volume"::float, extraction_date) as volume
from {{ source("PROD_LANDING" , "intrinio_realtime_equity_prices") }}
group by ticker
