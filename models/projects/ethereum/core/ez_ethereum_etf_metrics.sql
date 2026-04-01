-- LEGACY MODEL: This model uses onchain address-tracked ETF data.
-- The new Coinglass-sourced ETF metrics are in ez_ethereum_metrics_by_etf
-- (database: ethereum, schema: core, alias: ez_metrics_by_etf).
{{
    config(
        materialized="view",
        snowflake_warehouse="ETHEREUM",
        database="ethereum",
        schema="core",
        alias="ez_etf_metrics",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with etf_data as (
    select
        date
        , issuer
        , net_etf_flow_native
        , cumulative_etf_flow_native
        , net_etf_flow
        , cumulative_etf_flow
    from {{ ref('fact_ethereum_etf_flows') }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['etf_data'], column_name='issuer') }}
)

select
    date_spine.date
    , date_spine.issuer
    , etf_data.net_etf_flow_native
    , etf_data.cumulative_etf_flow_native
    , etf_data.net_etf_flow
    , etf_data.cumulative_etf_flow
from date_spine
left join etf_data using (date, issuer)
