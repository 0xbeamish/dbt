{{
    config(
        materialized="table",
        database="RESULTS",
        snowflake_warehouse="DREAMCASH",
        schema="EZ_METRICS_BY_DIMENSION",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with dreamcash_metrics as (
    select
        date
        , symbol as token
        , perp_txns
        , perp_dau
        , perp_fees
        -- HIP-3 spec: deployer earns 50% of trading fees
        , perp_fees * 0.5 as perp_revenue
        , perp_volume
        , open_interest
        , funding_rate
    from {{ ref('fact_dreamcash_metrics') }}
)

, date_spine as (
    {{ custom_date_spine(ctes_list=['dreamcash_metrics'], column_name='token') }}
)

select
    date_spine.date
    , date_spine.token
    , dreamcash_metrics.perp_txns
    , dreamcash_metrics.perp_dau
    , dreamcash_metrics.perp_fees
    , dreamcash_metrics.perp_revenue
    , dreamcash_metrics.perp_volume
    , dreamcash_metrics.open_interest
    , dreamcash_metrics.funding_rate
from date_spine
left join dreamcash_metrics using (date, token)
