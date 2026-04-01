{{
    config(
        materialized="table",
        snowflake_warehouse="AVANTIS",
        database="avantis",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}


with
    trading_volume_data as (
        select date, trading_volume, chain
        from {{ ref("fact_avantis_trading_volume_silver") }}
    ),
    unique_traders_data as (
        select date, unique_traders, chain
        from {{ ref("fact_avantis_unique_traders_silver") }}
    ),
    vault_data as (
        select
            date
            , chain
            , sum(balance_native) as tvl
        from {{ ref("fact_avantis_tvl_balances") }}
        where lower(symbol) = 'usdc'  -- Only USDC balances are counted per requirement
        group by date, chain
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'trading_volume_data',
                'unique_traders_data',
                'vault_data'
            ],
            column_name='chain'
        ) }}
    )

select
    date_spine.date
    , 'avantis' as app
    , 'DeFi' as category
    , date_spine.chain

    -- Standardized metrics
    , trading_volume as perp_volume
    , unique_traders as perp_dau
    , tvl
from date_spine
left join unique_traders_data using(date, chain)
left join trading_volume_data using(date, chain)
left join vault_data using(date, chain)
