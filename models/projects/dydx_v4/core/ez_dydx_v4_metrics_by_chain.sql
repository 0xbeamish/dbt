{{
    config(
        materialized="table",
        snowflake_warehouse="DYDX",
        database="dydx_v4",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    trading_volume_data as (
        select date, trading_volume
        from {{ ref("fact_dydx_v4_trading_volume") }}
    )
    , fees_data as (
        select date, maker_fees, taker_fees, fees
        from {{ ref("fact_dydx_v4_fees") }}
    )
    , chain_data as (
        select date, maker_fees, maker_rebates, txn_fees
        from {{ ref("fact_dydx_v4_txn_fees") }}
    )
    , trading_fees as (
        select date, total_fees
        from {{ ref("fact_dydx_v4_trading_fees") }}
    )
    , unique_traders_data as (
        select date, unique_traders
        from {{ ref("fact_dydx_v4_unique_traders") }}
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'trading_volume_data',
                'fees_data',
                'chain_data',
                'trading_fees',
                'unique_traders_data'
            ]
        ) }}
    )

select
    date_spine.date as date
    , 'dydx_v4' as app
    , 'DeFi' as category
    , 'dydx_v4' as chain
    , trading_volume_data.trading_volume
    , unique_traders_data.unique_traders
    , fees_data.maker_fees
    , fees_data.taker_fees
    , trading_fees.total_fees as trading_fees -- Trading fees is maker_fees+taker_fees
    , chain_data.txn_fees -- chain transaction fees (not really significant)
    -- standardize metrics
    , trading_volume_data.trading_volume as perp_volume
    , unique_traders_data.unique_traders as perp_dau
    , trading_fees.total_fees + chain_data.txn_fees as fees
    , case when date_spine.date > '2025-03-25' then fees_data.fees * 0.25 else 0 end as buybacks
from date_spine
left join trading_volume_data on date_spine.date = trading_volume_data.date
left join fees_data on date_spine.date = fees_data.date
left join chain_data on date_spine.date = chain_data.date
left join unique_traders_data on date_spine.date = unique_traders_data.date
left join trading_fees on date_spine.date = trading_fees.date
