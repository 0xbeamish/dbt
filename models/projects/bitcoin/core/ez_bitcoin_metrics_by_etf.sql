{{
    config(
        materialized="view",
        snowflake_warehouse="BITCOIN",
        database="bitcoin",
        schema="core",
        alias="ez_metrics_by_etf",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

select
    date
    , ticker as etf
    , etf_flows_native
    , etf_flows
    , etf_cumulative_flow
    , etf_aum_native
    , etf_aum
    , etf_premium_discount_to_nav
    , etf_spot_volume
from {{ ref('agg_coinglass_etf_metrics_by_ticker') }}
where asset = 'bitcoin'
