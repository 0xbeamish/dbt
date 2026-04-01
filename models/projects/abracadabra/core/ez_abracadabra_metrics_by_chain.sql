{{
    config(
        materialized="table",
        snowflake_warehouse="ARBITRUM_TVL_WH",
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    tvl_metrics as (
        select date, chain, sum(balance_usd) as tvl
        from {{ ref("fact_abracadabra_arbitrum_tvl") }}
        group by 1, 2
    )
select
    tvl_metrics.date
    , 'abracadabra' as artemis_id
    , 'arbitrum' as chain

    -- Standardized Metrics

    -- Usage Data
    , tvl_metrics.tvl

from tvl_metrics
where date < to_date(sysdate())
