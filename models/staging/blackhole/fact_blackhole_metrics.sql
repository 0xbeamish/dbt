{{
    config(
        materialized="table",
        snowflake_warehouse="BLACKHOLE",
    )
}}

WITH volume AS (
    SELECT 
        date,
        volume
    FROM {{ ref('fact_blackhole_volume') }}
),
transactions AS (
    SELECT 
        date,
        transactions
    FROM {{ ref('fact_blackhole_transactions') }}
),
users AS (
    SELECT 
        date,
        dau
    FROM {{ ref('fact_blackhole_users') }}
),
tvl AS (
    SELECT 
        date,
        tvl
    FROM {{ ref('fact_blackhole_tvl') }}
),
fees AS (
    SELECT 
        date,
        fees
    FROM {{ ref('fact_blackhole_fees') }}
),
all_dates AS (
    SELECT date FROM volume
    UNION
    SELECT date FROM transactions
    UNION
    SELECT date FROM users
    UNION
    SELECT date FROM tvl
    UNION
    SELECT date FROM fees
),
date_spine AS (
    SELECT date
    FROM {{ ref('dim_date_spine') }}
    WHERE date >= (SELECT MIN(date) FROM all_dates)
        AND date <= TO_DATE(SYSDATE())
)
SELECT 
    ds.date,
    volume.volume,
    transactions.transactions,
    users.dau,
    tvl.tvl,
    fees.fees
FROM date_spine ds
LEFT JOIN volume ON ds.date = volume.date
LEFT JOIN transactions ON ds.date = transactions.date
LEFT JOIN users ON ds.date = users.date
LEFT JOIN tvl ON ds.date = tvl.date
LEFT JOIN fees ON ds.date = fees.date
ORDER BY ds.date

