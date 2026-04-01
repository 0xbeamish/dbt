{{
    config(
        materialized="table",
        snowflake_warehouse="DYDX",
        database="dydx",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    trading_volume_data_v4 as (
        select date, trading_volume
        from {{ ref("fact_dydx_v4_trading_volume") }}
    )
    , fees_data_v4 as (
        select date, maker_fees, taker_fees, fees
        from {{ ref("fact_dydx_v4_fees") }}
    )
    , chain_data_v4 as (
        select date, maker_fees, maker_rebates, txn_fees
        from {{ ref("fact_dydx_v4_txn_fees") }}
    )
    , trading_fees_v4 as (
        select date, total_fees
        from {{ ref("fact_dydx_v4_trading_fees") }}
    )
    , unique_traders_data_v4 as (
        select date, unique_traders
        from {{ ref("fact_dydx_v4_unique_traders") }}
    )
    , trading_volume_data as (
        select date, trading_volume
        from {{ ref("fact_dydx_trading_volume") }}
        where market_pair is null
    )
    , unique_traders_data as (
        select date, unique_traders
        from {{ ref("fact_dydx_unique_traders") }}
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'trading_volume_data_v4',
                'fees_data_v4',
                'chain_data_v4',
                'trading_fees_v4',
                'unique_traders_data_v4',
                'trading_volume_data',
                'unique_traders_data'
            ]
        ) }}
    )

select 
    date_spine.date as date
    , 'dydx' as artemis_id
    , 'starkware' as chain

    --Usage Data
    , unique_traders_data.unique_traders as perp_dau
    , unique_traders_data.unique_traders as dau
    , trading_volume_data.trading_volume as perp_volume
    
     --Fee Data
    , NULL as txn_fees
    , NULL as trading_fees
    , NULL as fees

from date_spine
left join unique_traders_data using (date)
left join trading_volume_data using (date)
union all 
select 
    date_spine.date as date
    , 'dydx' as artemis_id
    , 'dydx' as chain

    --Usage Data
    , unique_traders as perp_dau
    , unique_traders as dau
    , trading_volume as perp_volume

    --Fee Data
    , txn_fees
    , total_fees as trading_fees
    , txn_fees + trading_fees as fees

from date_spine
left join trading_volume_data_v4 using (date)
left join fees_data_v4 using (date)
left join chain_data_v4 using (date)
left join unique_traders_data_v4 using (date)
left join trading_fees_v4 using (date)
