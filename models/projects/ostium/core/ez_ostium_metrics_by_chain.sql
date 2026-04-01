{{
    config(
        materialized="view",
        database="ostium",
        snowflake_warehouse="OSTIUM",
        schema="core",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias="ez_metrics_by_chain"
    )
}}

with ostium_metrics as (
    select
        date
        , 'arbitrum' as chain
        , trades
        , traders
        , markets
        , volume_usd
        , total_fees
    from {{ ref("fact_ostium_metrics") }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
        'ostium_metrics'
    ], column_name='chain') }}
)

select
    date_spine.date
    , date_spine.chain

    --Standardized Metrics

    --Usage Metrics
    , coalesce(ostium_metrics.trades, 0) as perp_txns
    , coalesce(ostium_metrics.traders, 0) as perp_dau
    , coalesce(ostium_metrics.markets, 0) as perp_markets
    , coalesce(ostium_metrics.volume_usd, 0) as perp_volume

    --Cashflow Metrics
    , coalesce(greatest(ostium_metrics.total_fees, 0), 0) as perp_fees
    , coalesce(greatest(ostium_metrics.total_fees, 0), 0) as fees
    
from date_spine
left join ostium_metrics using (date, chain)