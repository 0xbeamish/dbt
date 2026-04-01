{{
    config(
        materialized="table",
        snowflake_warehouse="ZCASH",
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    fundamental_data as (
        select
            date
            , txns
            , gas_usd as fees
            , gas as fees_native
        from {{ ref("fact_zcash_gas_gas_usd_txns") }}
    )
    , github_data as ({{ get_github_metrics("zcash") }})
    , price_data as ({{ get_coingecko_metrics('zcash') }})
    , date_spine as (
        select
            date
        from {{ ref("dim_date_spine") }}
        where date >= (select min(date) from fundamental_data)
        and date < to_date(sysdate())
    )
select
    ds.date
    , 'zcash' as chain
    , 'zcash' as artemis_id
    -- Standardized Metrics
    -- Market Data
    , price
    , market_cap
    , fdmc
    , token_volume
    --chain metrics
    , txns as chain_txns
    , fees as fees
    , fees_native as fees_native
    -- Developer Metrics
    , weekly_commits_core_ecosystem
    , weekly_commits_sub_ecosystem
    , weekly_developers_core_ecosystem
    , weekly_developers_sub_ecosystem
    , token_turnover_circulating
    , token_turnover_fdv

from date_spine ds
left join fundamental_data f using (date)
left join github_data using (date)
left join price_data using (date)
