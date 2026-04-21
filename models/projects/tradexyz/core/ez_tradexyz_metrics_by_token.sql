{{
    config(
        materialized="table",
        database="TRADEXYZ",
        snowflake_warehouse="TRADEXYZ",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with tradexyz_metrics as (
    select
        date
        , symbol as token
        , perp_txns
        , perp_dau
        , perp_fees
        , perp_fees * 0.5 as perp_revenue
        , perp_volume
        , open_interest
        , funding_rate
    from {{ ref('fact_tradexyz_metrics') }}
)

, date_spine as (
    {{ custom_date_spine(ctes_list=['tradexyz_metrics'], column_name='token') }}
)

select
    date_spine.date
    , date_spine.token
    , tradexyz_metrics.perp_txns
    , tradexyz_metrics.perp_dau
    , tradexyz_metrics.perp_fees
    , tradexyz_metrics.perp_revenue
    , tradexyz_metrics.perp_volume
    , tradexyz_metrics.open_interest
    , tradexyz_metrics.funding_rate
from date_spine
left join tradexyz_metrics using (date, token)
