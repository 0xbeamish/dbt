{{
    config(
        materialized="table",
        snowflake_warehouse="EXTENDED",
    )
}}

WITH fees AS (
    SELECT 
        date,
        perp_fees
    FROM {{ ref('fact_extended_fees') }}
),
oi AS (
    SELECT 
        date,
        SUM(open_interest_usd) as open_interest
    FROM {{ ref('fact_extended_oi') }}
    GROUP BY 1
),
volume AS (
    SELECT 
        date,
        SUM(trading_volume) as volume,
        sum(trades_num) as trades
    FROM {{ ref('fact_extended_volume') }}
    GROUP BY 1
)
SELECT 
    COALESCE(fees.date, oi.date, volume.date) as date,
    fees.perp_fees,
    volume.volume as perp_volume,
    volume.trades as perp_txns,
    oi.open_interest
FROM fees
FULL OUTER JOIN oi ON oi.date = fees.date
FULL OUTER JOIN volume ON volume.date = COALESCE(fees.date, oi.date)

