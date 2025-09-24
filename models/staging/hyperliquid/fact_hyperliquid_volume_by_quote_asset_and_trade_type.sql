{{
    config(
        materialized = 'table',
        snowflake_warehouse = 'HYPERLIQUID',
    )
}}

WITH volume_by_quote_asset AS (
    select 
        date 
        , quote_asset as token
        , case 
            when direction in ('Buy', 'Sell') then 'spot'
            else 'perp'
        end as trade_type
        , sum(size * price) / 2 as volume -- dividing by 2 because our trades data includes records for both sides (buy and sell)
    from {{ ref('fact_hyperliquid_trades') }}
    group by 1, 2, 3
)

, volume_by_stablecoin_base_assets AS (
    select 
        date 
        , base_asset as token
        , case 
            when direction in ('Buy', 'Sell') then 'spot'
            else 'perp'
        end as trade_type
        , sum(size * price) / 2 as volume -- dividing by 2 because our trades data includes records for both sides (buy and sell)
    from {{ ref('fact_hyperliquid_trades') }}
    where base_asset LIKE '%USD%'
    group by 1, 2, 3
)

, unioned AS (
    select * from volume_by_quote_asset
    union all
    select * from volume_by_stablecoin_base_assets
)

select 
    date 
    , token
    , trade_type
    , SUM(volume) as volume
from unioned
group by 1, 2, 3