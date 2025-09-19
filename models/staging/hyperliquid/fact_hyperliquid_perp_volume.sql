{{ config(materialized="table", snowflake_warehouse="HYPERLIQUID") }}

with
    max_date as (
        select max(extraction_date) as extraction_date
        from {{ source("PROD_LANDING", "raw_hyperliquid_trading_volume") }}
    )
    
    , trading_volume_market as (
        -- historical data from stats.hyperliquid.xyz
        select
            try_to_date(f.value:time::string) as date
            , try_to_numeric(f.value:total_volume::string) as trading_volume
            , f.value:coin::string as token
        from {{ source("PROD_LANDING", "raw_hyperliquid_trading_volume") }} t,
            lateral flatten(input => parse_json(t.source_json):chart_data) as f
        where 1=1
            and extraction_date in (select extraction_date from max_date)
            and date < '2025-05-26' -- after this date, we use the perp trades data

        union all

        -- perp trades data from node provider
        select 
            date
            , sum(price * size) / 2 as trading_volume
            , base_asset as token
        from {{ ref("fact_hyperliquid_perp_trades") }}
        where direction in ('Open Short', 'Open Long', 'Close Long', 'Close Short', 'Long > Short', 'Short > Long')
        group by date, base_asset
        
    )
select
    date
    , trading_volume
    , token
    , 'hyperliquid' as app
    , 'hyperliquid' as chain
    , 'DeFi' as category
from trading_volume_market
order by date desc
