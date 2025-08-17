{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
    )
}}

with
    max_date as (
        select max(extraction_date) as extraction_date
        from {{ source("PROD_LANDING", "raw_hyperliquid_open_interest") }}
    )
    , latest_source_json as (
        select
            a.value:time::date as date
            , a.value:coin::string as token
            , a.value:open_interest::number as open_interest
        from {{ source("PROD_LANDING", "raw_hyperliquid_open_interest") }},
        lateral flatten(input => source_json:chart_data) a
        where extraction_date in (select extraction_date from max_date)
    )
select
    date
    , open_interest
    , token
    , 'hyperliquid' as app
    , 'hyperliquid' as chain
    , 'DeFi' as category
from latest_source_json
order by date desc
