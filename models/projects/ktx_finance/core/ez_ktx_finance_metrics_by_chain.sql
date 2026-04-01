{{
    config(
        materialized="table",
        snowflake_warehouse="KTX_FINANCE",
        database="ktx_finance",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    trading_volume_data as (
        select date, trading_volume, chain
        from {{ ref("fact_ktx_finance_trading_volume") }}
    ),
    unique_traders_data as (
        select date, unique_traders, chain
        from {{ ref("fact_ktx_finance_unique_traders") }}
    )
    , date_chain_spine AS (
        SELECT
            date
            , chain
        FROM {{ ref("dim_date_spine") }}
        CROSS JOIN (SELECT DISTINCT chain FROM trading_volume_data)
        WHERE date >= (SELECT MIN(date) FROM trading_volume_data)
        AND date < to_date(sysdate())
    )
select
    dcs.date
    , 'ktx_finance' as app
    , 'DeFi' as category
    , dcs.chain

    -- Standardized Metrics
    , td.trading_volume as perp_volume
    , utd.unique_traders as perp_dau
from date_chain_spine dcs
left join unique_traders_data utd using(date, chain)
left join trading_volume_data td using(date, chain)
