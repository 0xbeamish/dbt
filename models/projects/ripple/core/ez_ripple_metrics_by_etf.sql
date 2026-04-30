{{
    config(
        materialized="view",
        database="ripple",
        schema="core",
        alias="ez_metrics_by_etf",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        snowflake_warehouse='RIPPLE'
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
from {{ ref('agg_coinglass_etf_metrics_by_ticker') }}
where asset = 'xrp'
