{{
    config(
        materialized="table",
        snowflake_warehouse="GAINS_NETWORK",
        database="gains_network",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    gains_data as (
        with agg as (
            select date, sum(trading_volume) as trading_volume, sum(unique_traders) as unique_traders, chain
            from {{ ref("fact_gains_trading_volume_unique_traders") }}
            
            group by date, chain
            UNION ALL
            SELECT date, sum(trading_volume) as trading_volume, sum(unique_traders) as unique_traders, chain
            from {{ ref("fact_gains_data_v8_v9") }}
            
            group by date, chain
        )
        select date, sum(trading_volume) as trading_volume, sum(unique_traders) as unique_traders, chain
        from agg
        group by date, chain
    ),
    date_spine as (
        {{ custom_date_spine(ctes_list=['gains_data'], column_name='chain') }}
    )

select
    date_spine.date
    , 'gains-network' as app
    , 'DeFi' as category
    , date_spine.chain
    , gains_data.trading_volume
    , gains_data.unique_traders
    -- standardize metrics
    , gains_data.trading_volume as perp_volume
    , gains_data.unique_traders as perp_dau
from date_spine
left join gains_data using (date, chain)
