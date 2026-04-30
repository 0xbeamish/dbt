{{
    config(
        materialized = 'table',
        snowflake_warehouse='HYPERLIQUID'
    )
}}

select 
    date 
    , base_asset as token
    , case 
        when direction in ('Buy', 'Sell') then 'spot'
        else 'perp'
    end as trade_type
    , sum(size * price) / 2 as volume -- dividing by 2 because our trades data includes records for both sides (buy and sell)
from {{ ref('fact_hyperliquid_trades') }}
group by 1, 2, 3