{{ config(materialized="table", snowflake_warehouse="HYPERLIQUID") }}

with
    max_date as (
        select max(extraction_date) as extraction_date
        from {{ source("PROD_LANDING", "raw_hyperliquid_liquidation_by_coin") }}
    )
    , liquidation_data as (
        -- historical data from stats.hyperliquid.xyz
        select
            try_to_date(f.value:time::string) as date
            , try_to_numeric(f.value:daily_notional_liquidated::string) as liquidation
            , f.value:coin::string as token
        from {{ source("PROD_LANDING", "raw_hyperliquid_liquidation_by_coin") }} t,
            lateral flatten(input => parse_json(t.source_json):chart_data) as f
        where 1=1
            and extraction_date in (select extraction_date from max_date)
    )
select
    date
    , liquidation
    , token
    , 'hyperliquid' as app
    , 'hyperliquid' as chain
    , 'DeFi' as category
from liquidation_data
order by date desc
