{{
    config(
        materialized="table",
        snowflake_warehouse="EDGEX",
    )
}}

WITH fees AS (
    SELECT
        date,
        sum(fees) as fees,
        sum(revenue) as revenue
    FROM {{ ref('fact_edgex_fees') }}
    GROUP BY 1
),
trading_data AS (
    SELECT
        date,
        sum(trades) as trades,
        sum(volume) as volume
    FROM {{ ref('fact_edgex_trading_data') }}
    GROUP BY 1
),
open_interest AS (
    SELECT
        date,
        sum(open_interest) as open_interest
    FROM {{ ref('fact_edgex_oi') }}
    GROUP BY 1
),
tvl AS (
    SELECT
        date,
        sum(tvl) as tvl
    FROM {{ ref('fact_edgex_tvl') }}
    GROUP BY 1
)
SELECT
    date,
    sum(fees) as perp_fees,
    sum(revenue) as perp_revenue,
    sum(trades) as perp_txns,
    sum(volume) as perp_volume,
    sum(open_interest) as open_interest,
    sum(tvl) as tvl
FROM fees
left join trading_data using(date)
left join open_interest using(date)
left join tvl using(date)
GROUP BY date