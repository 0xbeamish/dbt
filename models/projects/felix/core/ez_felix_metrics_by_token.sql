{{
    config(
        materialized="table",
        database="RESULTS",
        snowflake_warehouse="FELIX",
        schema="EZ_METRICS_BY_DIMENSION",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with felix_metrics as (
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
    from {{ ref('fact_felix_metrics') }}
)

, date_spine as (
    {{ custom_date_spine(ctes_list=['felix_metrics'], column_name='token') }}
)

select
    date_spine.date
    , date_spine.token
    , felix_metrics.perp_txns
    , felix_metrics.perp_dau
    , felix_metrics.perp_fees
    , felix_metrics.perp_revenue
    , felix_metrics.perp_volume
    , felix_metrics.open_interest
    , felix_metrics.funding_rate
from date_spine
left join felix_metrics using (date, token)
