{{ config(materialized="table", snowflake_warehouse="DRIFT") }}
with daily_market_metrics as (
    select 
        ticker_id
        , date_trunc('day', timestamp) as date
        , count(distinct user_address) as number_of_traders
        , count_if(quote_asset_amount_filled is not null) as unique_trades
        , sum(quote_asset_amount_filled) as volume
    from {{ ref("fact_drift_action_order_decoded") }}
    where market_type = 'perp'
    group by 
        ticker_id
        , date_trunc('day', timestamp)
),

ranked_markets as (
    select 
        ticker_id
        , date
        , number_of_traders
        , unique_trades
        , volume
        , rank() over (partition by date order by volume desc) as volume_rank
    from daily_market_metrics
),

categorized_markets as (
    select 
        case 
            when volume_rank <= 5 then ticker_id
            else 'OTHER-PERP' 
        end as type
        , date
        , number_of_traders
        , unique_trades
        , volume
        , volume_rank
    from ranked_markets
)

select 
    type as ticker_id
    , date
    , sum(number_of_traders) as number_of_traders
    , sum(unique_trades) as unique_trades
    , sum(volume) as volume
    , type
    , sum(volume) / sum(number_of_traders) as avg_volume_per_user
    , case 
        when type = 'OTHER-PERP' then 999
        else min(volume_rank)
      end as volume_rank
from categorized_markets
group by 
    type
    , date
order by 
    date desc
    , volume_rank asc
