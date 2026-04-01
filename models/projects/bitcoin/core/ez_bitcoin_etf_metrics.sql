-- LEGACY MODEL: This model uses onchain address-tracked ETF data.
-- The new Coinglass-sourced ETF metrics are in ez_bitcoin_metrics_by_etf
-- (database: bitcoin, schema: core, alias: ez_metrics_by_etf).
{{
    config(
        materialized="view",
        snowflake_warehouse="BITCOIN",
        database="bitcoin",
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
        , etf_ticker
        , net_etf_flow_native
        , cumulative_etf_flow_native
        , net_etf_flow
        , cumulative_etf_flow
    from {{ ref('fact_bitcoin_etf_flows') }}
)
, date_spine as (
    select
        d.date
        , dims.issuer
        , dims.etf_ticker
    from {{ ref('dim_date_spine') }} d
    cross join (select distinct issuer, etf_ticker from etf_data) dims
    where d.date >= (select min(date) from etf_data)
    and d.date < to_date(sysdate())
)

select
    date_spine.date
    , date_spine.issuer
    , date_spine.etf_ticker
    , etf_data.net_etf_flow_native
    , etf_data.cumulative_etf_flow_native
    , etf_data.net_etf_flow
    , etf_data.cumulative_etf_flow
from date_spine
left join etf_data using (date, issuer, etf_ticker)
