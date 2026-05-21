{{
    config(
        materialized="table",
        database="RESULTS",
        snowflake_warehouse="VENTUALS",
        schema="EZ_METRICS_BY_DIMENSION",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with ventuals_metrics as (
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
    from {{ ref('fact_ventuals_metrics') }}
)

, date_spine as (
    {{ custom_date_spine(ctes_list=['ventuals_metrics'], column_name='token') }}
)

select
    date_spine.date
    , date_spine.token
    , ventuals_metrics.perp_txns
    , ventuals_metrics.perp_dau
    , ventuals_metrics.perp_fees
    , ventuals_metrics.perp_revenue
    , ventuals_metrics.perp_volume
    , ventuals_metrics.open_interest
    , ventuals_metrics.funding_rate
from date_spine
left join ventuals_metrics using (date, token)
