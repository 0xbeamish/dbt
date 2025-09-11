{{
    config(
        materialized="table",
        snowflake_warehouse="POLKADOT"
    )
}}

WITH
metrics AS (
    SELECT
        date,
        COUNT(*) AS txns,
        COUNT(DISTINCT signer_id) AS dau,
        SUM(fees_native) AS fees_native,
        SUM(fees_usd) AS fees_usd
    FROM {{ ref("fact_polkadot_bridgehub_transactions") }}
    WHERE signer_id IS NOT NULL
      AND date < TO_DATE(SYSDATE())
    GROUP BY date
),

user_days AS (
    SELECT DISTINCT
        date,
        signer_id
    FROM {{ ref("fact_polkadot_bridgehub_transactions") }}
    WHERE signer_id IS NOT NULL
      AND date < TO_DATE(SYSDATE())
),

date_spine AS (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= (SELECT MIN(date) FROM user_days)
      AND date < TO_DATE(SYSDATE())
),

wau AS (
    SELECT
        d.date,
        COUNT(DISTINCT u.signer_id) AS wau
    FROM date_spine d
    JOIN user_days u
      ON u.date BETWEEN DATEADD(day, -6, d.date) AND d.date
    GROUP BY d.date
),

mau AS (
    SELECT
        d.date,
        COUNT(DISTINCT u.signer_id) AS mau
    FROM date_spine d
    JOIN user_days u
      ON u.date BETWEEN DATEADD(day, -29, d.date) AND d.date
    GROUP BY d.date
)

SELECT
    m.date,
    m.txns,
    m.dau,
    w.wau,
    mau.mau,
    m.fees_native,
    m.fees_usd
FROM metrics m
LEFT JOIN wau w USING (date)
LEFT JOIN mau USING (date)
ORDER BY m.date
