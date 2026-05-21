{{
    config(
        materialized="table",
        database="RESULTS",
        snowflake_warehouse="KINETIQ_MARKETS",
        schema="EZ_METRICS_BY_DIMENSION",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with kinetiq_metrics as (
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
    from {{ ref('fact_kinetiq_markets_metrics') }}
)

, date_spine as (
    {{ custom_date_spine(ctes_list=['kinetiq_metrics'], column_name='token') }}
)

select
    date_spine.date
    , date_spine.token
    , kinetiq_metrics.perp_txns
    , kinetiq_metrics.perp_dau
    , kinetiq_metrics.perp_fees
    , kinetiq_metrics.perp_revenue
    , kinetiq_metrics.perp_volume
    , kinetiq_metrics.open_interest
    , kinetiq_metrics.funding_rate
from date_spine
left join kinetiq_metrics using (date, token)
