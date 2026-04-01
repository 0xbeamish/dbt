{{
    config(
        materialized="table",
        snowflake_warehouse="APEX",
        database="apex",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}


with
    trading_volume_data as (
        select date, coalesce(trading_volume, 0) as trading_volume, chain
        from {{ ref("fact_apex_trading_volume") }}
    ),
    market_metrics as ({{ get_coingecko_metrics("apex-token-2") }}),
    date_spine as (
        {{ custom_date_spine(ctes_list=[
                'trading_volume_data'
            ], column_name='chain'
        ) }}
    )
select
    date_spine.date
    , 'apex' as artemis_id
    , date_spine.chain

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Data
    , trading_volume_data.trading_volume as perp_volume

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

from date_spine
left join trading_volume_data using (date, chain)
left join market_metrics using (date)
