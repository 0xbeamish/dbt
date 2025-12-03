{{
    config(
        materialized="table",
        snowflake_warehouse="MYRIADMARKET",
    )
}}

WITH volume AS (
    SELECT 
        date,
        volume
    FROM {{ ref('fact_myriadmarket_volume') }}
),
oi AS (
    SELECT 
        date,
        open_interest
    FROM {{ ref('fact_myriadmarket_oi') }}
),
transactions AS (
    SELECT 
        date,
        transactions
    FROM {{ ref('fact_myriadmarket_transactions') }}
),
fees AS (
    SELECT 
        date,
        fees
    FROM {{ ref('fact_myriadmarket_fees') }}
),
dau AS (
    SELECT 
        date,
        dau
    FROM {{ ref('fact_myriadmarket_dau') }}
),
date_spine AS (
    SELECT date
    FROM {{ ref('dim_date_spine') }}
    WHERE date BETWEEN (SELECT MIN(date) FROM volume) AND TO_DATE(SYSDATE())
)
SELECT
    ds.date,
    v.volume,
    o.open_interest,
    t.transactions,
    f.fees,
    dau.dau
FROM date_spine ds
LEFT JOIN volume v USING(date)
LEFT JOIN oi o USING(date)
LEFT JOIN transactions t USING(date)
LEFT JOIN fees f USING(date)
LEFT JOIN dau USING(date)
ORDER BY ds.date