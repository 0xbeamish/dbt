{{
    config(
        materialized="table",
        snowflake_warehouse="POLKADOT"
    )
}}

WITH
burns AS (
    SELECT
        MAX(chain) AS chain,
        date,
        SUM(burns_native) AS burns_native,
        SUM(burns) AS burns
    FROM {{ ref("fact_polkadot_burns") }}
    WHERE date < TO_DATE(SYSDATE())
    GROUP BY date
),

fundamental_metrics AS (
    SELECT
        MAX(chain) AS chain,
        date,
        COUNT(*) AS txns,
        COUNT(DISTINCT signer_id) AS dau,
        SUM(fees_native) AS fees_native,
        SUM(fees_usd) AS fees_usd
    FROM {{ ref("fact_polkadot_transactions") }}
    WHERE signer_id IS NOT NULL
      AND date < TO_DATE(SYSDATE())
    GROUP BY date
),

/* --- distinct user activity to drive exact WAU/MAU --- */
user_days AS (
    SELECT DISTINCT
        date,
        signer_id
    FROM {{ ref("fact_polkadot_transactions") }}
    WHERE signer_id IS NOT NULL
      AND date < TO_DATE(SYSDATE())
),

date_spine AS (
    SELECT date
    FROM pc_dbt_db.prod.dim_date_spine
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
),

/* --- combine your daily fundamentals + burns --- */
fm AS (
    SELECT
        COALESCE(f.chain, b.chain) AS chain,
        COALESCE(f.date, b.date) AS date,
        COALESCE(f.txns, 0) AS txns,
        COALESCE(f.dau, 0) AS dau,
        COALESCE(f.fees_native, 0) AS fees_native,
        COALESCE(f.fees_usd, 0) AS fees_usd,
        COALESCE(b.burns_native, 0) AS burns_native,
        COALESCE(b.burns, 0) AS burns
    FROM fundamental_metrics f
    LEFT JOIN burns b
      ON f.date = b.date
     AND COALESCE(f.date, b.date) < TO_DATE(SYSDATE())
)

SELECT
    fm.chain,
    fm.date,
    fm.txns,
    fm.dau,
    w.wau,
    m.mau,
    fm.fees_native,
    fm.fees_usd,
    fm.burns_native,
    fm.burns
FROM fm
LEFT JOIN wau w USING (date)
LEFT JOIN mau m USING (date)
ORDER BY fm.date