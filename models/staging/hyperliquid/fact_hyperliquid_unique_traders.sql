{{ config(materialized="table", snowflake_warehouse="HYPERLIQUID") }}

with
    latest_source_json as (
        select extraction_date, source_url, source_json
        from {{ source("PROD_LANDING", "raw_hyperliquid_unique_traders") }}
        where extraction_date = (select max(extraction_date) from {{ source("PROD_LANDING", "raw_hyperliquid_unique_traders") }})
    )
    , extracted_unique_traders as (
        select
            date(a.value:time) as date
            , a.value:daily_unique_users::number as daily_unique_users
            , a.value:percentage_of_total_users::float as percentage_of_total_users
            , a.value:daily_unique_users::number / a.value:percentage_of_total_users::float as total_unique_traders
            , a.value:coin::string as token
        from latest_source_json, lateral flatten(input => parse_json(source_json):chart_data) a
    )
select
    date
    , token
    , daily_unique_users
    , percentage_of_total_users
    , total_unique_traders
    , 'hyperliquid' as app
    , 'hyperliquid' as chain
    , 'DeFi' as category
from extracted_unique_traders
