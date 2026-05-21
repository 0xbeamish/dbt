{{
    config(
        materialized="table",
        database="RESULTS",
        snowflake_warehouse="HYENA",
        schema="EZ_METRICS_BY_DIMENSION",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with hyena_metrics as (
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
    from {{ ref('fact_hyena_metrics') }}
)

, date_spine as (
    {{ custom_date_spine(ctes_list=['hyena_metrics'], column_name='token') }}
)

select
    date_spine.date
    , date_spine.token
    , hyena_metrics.perp_txns
    , hyena_metrics.perp_dau
    , hyena_metrics.perp_fees
    , hyena_metrics.perp_revenue
    , hyena_metrics.perp_volume
    , hyena_metrics.open_interest
    , hyena_metrics.funding_rate
from date_spine
left join hyena_metrics using (date, token)
