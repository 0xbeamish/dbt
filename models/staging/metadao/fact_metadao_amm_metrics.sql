{{
    config(
        materialized="table",
        snowflake_warehouse="METADAO",
    )
}}

WITH volume AS (
    SELECT 
        date,
        volume
    FROM {{ ref('fact_metadao_amm_volume') }}
),
fees AS (
    SELECT 
        date,
        fees
    FROM {{ ref('fact_metadao_amm_fees') }}
),
transactions AS (
    SELECT 
        date,
        transactions
    FROM {{ ref('fact_metadao_amm_txns') }}
),
dau AS (
    SELECT 
        date,
        dau
    FROM {{ ref('fact_metadao_amm_users') }}
),
date_spine AS (
    SELECT date
    FROM {{ ref('dim_date_spine') }}
    WHERE date BETWEEN (SELECT MIN(date) FROM volume) AND TO_DATE(SYSDATE())
)
SELECT
    ds.date,
    v.volume,
    f.fees,
    t.transactions,
    dau.dau
FROM date_spine ds
LEFT JOIN volume v USING(date)
LEFT JOIN fees f USING(date)
LEFT JOIN transactions t USING(date)
LEFT JOIN dau USING(date)
ORDER BY ds.date

