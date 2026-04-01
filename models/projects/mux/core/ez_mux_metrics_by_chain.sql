{{
    config(
        materialized="table",
        snowflake_warehouse="MUX",
        database="mux",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with 
    mux_data as (
        select date, trading_volume, unique_traders, chain
        from {{ ref("fact_mux_trading_volume_unique_traders") }}
        
    )
    , token_incentives as (
        select
            date,
            'arbitrum' as chain,
            sum(token_incentives) as token_incentives
        from {{ ref("fact_mux_token_incentives") }}
        group by date, chain
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'mux_data',
                'token_incentives'
            ],
            column_name='chain'
        ) }}
    )

select
    date_spine.date
    , 'mux' as artemis_id
    , date_spine.chain
    -- Standardized Metrics
    -- Usage Metrics
    , mux_data.trading_volume as perp_volume
    , mux_data.unique_traders as perp_dau
from date_spine
left join mux_data using(date, chain)
left join token_incentives using(date, chain)
