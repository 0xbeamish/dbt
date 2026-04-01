{{
    config(
        materialized="table",
        snowflake_warehouse="POLYMARKET",
        database="polymarket",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

WITH metrics as (
    SELECT
        date,
        dau,
        volume,
        txns,
        open_interest
     FROM {{ ref("fact_polymarket_metrics") }}
),
metrics_without_sports as (
    SELECT
        date,
        sum(spot_volume) as spot_volume_without_sports,
        sum(open_interest) as open_interest_without_sports
    FROM {{ ref("fact_polymarket_metrics_without_sports") }}
    GROUP BY 1
),
fees_revenue_data as (
    SELECT date, fees, revenue
    FROM {{ ref("fact_polymarket_fees_revenue") }}
),
date_spine AS (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= '2020-09-01' AND date < to_date(sysdate())
)

SELECT
    date_spine.date
    , 'polymarket' as artemis_id
    , 'polygon' as chain

    -- Standardized Metrics
    , metrics.dau as spot_dau
    , metrics.dau as dau
    , metrics.volume as spot_volume
    , metrics.txns as spot_txns
    , metrics.txns as txns
    , metrics.open_interest
    -- TVL = Open Interest for prediction markets (previously used USDC balances which undercounted)
    , metrics.open_interest as tvl

    -- Fee Data
    , coalesce(fees_revenue_data.fees, 0) as fees

    -- Bespoke Metrics
    , metrics_without_sports.spot_volume_without_sports as spot_volume_without_sports
    , metrics_without_sports.open_interest_without_sports as open_interest_without_sports

FROM date_spine
LEFT JOIN metrics USING (date)
LEFT JOIN metrics_without_sports USING (date)
LEFT JOIN fees_revenue_data USING (date)
