{{
    config(
        materialized="table",
        database="RESULTS",
        snowflake_warehouse="PARAGON",
        schema="EZ_METRICS_BY_DIMENSION",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with paragon_metrics as (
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
    from {{ ref('fact_paragon_metrics') }}
)

, date_spine as (
    {{ custom_date_spine(ctes_list=['paragon_metrics'], column_name='token') }}
)

select
    date_spine.date
    , date_spine.token
    , paragon_metrics.perp_txns
    , paragon_metrics.perp_dau
    , paragon_metrics.perp_fees
    , paragon_metrics.perp_revenue
    , paragon_metrics.perp_volume
    , paragon_metrics.open_interest
    , paragon_metrics.funding_rate
from date_spine
left join paragon_metrics using (date, token)
