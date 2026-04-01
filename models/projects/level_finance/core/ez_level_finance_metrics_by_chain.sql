{{
    config(
        materialized="table",
        snowflake_warehouse="LEVEL_FINANCE",
        database="level_finance",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    trading_volume_data as (
        select date, trading_volume, chain
        from {{ ref("fact_level_finance_trading_volume") }}
        where chain is not null
    ),
    unique_traders_data as (
        select date, unique_traders, chain
        from {{ ref("fact_level_finance_unique_traders") }}
        where chain is not null
    ), 
    date_chain_spine AS (
        SELECT
            date
            , chain
        FROM {{ ref("dim_date_spine") }}
        CROSS JOIN (SELECT DISTINCT chain FROM trading_volume_data)
        WHERE date >= (SELECT MIN(date) FROM trading_volume_data)
        AND date < to_date(sysdate())
    )
select 
    dcs.date as date
    , 'level_finance' as app
    , 'DeFi' as category
    , dcs.chain
    
    -- Standardized Metrics
    , trading_volume as perp_volume
    , unique_traders as perp_dau
from date_chain_spine dcs
left join unique_traders_data utd using(date, chain)
left join trading_volume_data using(date, chain)
