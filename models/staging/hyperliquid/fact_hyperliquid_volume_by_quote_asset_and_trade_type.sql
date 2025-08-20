{{
    config(
        materialized = 'table',
    )
}}

select 
    date 
    , quote_asset as token
    , case 
        when direction in ('Buy', 'Sell') then 'spot'
        else 'perp'
    end as trade_type
    , sum(size * price) as volume
from {{ ref('fact_hyperliquid_trades') }}
group by 1, 2, 3