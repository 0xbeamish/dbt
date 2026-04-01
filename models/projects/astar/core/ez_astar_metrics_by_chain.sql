{{
    config(
        materialized="table",
        snowflake_warehouse="ASTAR",
        database="astar",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}
with
    fundamental_data as (
        select
            date,
            txns,
            daa,
            fees_native,
            fees_usd
        from {{ ref("fact_astar_fundamental_metrics") }}
    ),
    price_data as ({{ get_coingecko_metrics("astar") }}),
    date_spine as (
        select distinct ds.date
        from {{ ref("dim_date_spine") }} ds
        where ds.date >= (select min(date) from fundamental_data)
            and ds.date < to_date(sysdate())
    )
select
    date_spine.date
    , 'astar' as artemis_id
    , 'astar' as chain
    -- Standardized Metrics
    -- Market Data
    , price_data.price
    , price_data.market_cap as market_cap
    , price_data.fdmc
    , price_data.token_volume

    -- Chain Metrics
    , fundamental_data.daa as chain_dau
    , fundamental_data.daa as dau
    , fundamental_data.txns as chain_txns
    , fundamental_data.txns

    --Fee Data
    , coalesce(fundamental_data.fees_native, 0) as fees_native
    , coalesce(fundamental_data.fees_usd, 0) as fees

    --Token Turnover/Other Data
    , price_data.token_turnover_circulating
    , price_data.token_turnover_fdv

from date_spine
left join fundamental_data using (date)
left join price_data using (date)
