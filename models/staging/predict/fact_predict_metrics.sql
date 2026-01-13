{{ config(
    materialized="table",
    snowflake_warehouse="PREDICT"
) }}

WITH volume AS (
    SELECT
        date,
        volume_notional as spot_volume
    FROM {{ ref('fact_predict_volume') }}
),

users AS (
    SELECT
        date,
        users as spot_dau
    FROM {{ ref('fact_predict_users') }}
),

transactions AS (
    SELECT
        date,
        transactions as spot_txns
    FROM {{ ref('fact_predict_transactions') }}
),

oi AS (
    SELECT
        date,
        open_interest
    FROM {{ ref('fact_predict_tvl') }}
),

min_date AS (
    SELECT MIN(date) as start_date
    FROM (
        SELECT date FROM volume
        UNION ALL
        SELECT date FROM users
        UNION ALL
        SELECT date FROM transactions
        UNION ALL
        SELECT date FROM oi
    )
),

date_spine AS (
    SELECT date
    FROM {{ ref('dim_date_spine') }}
    WHERE date >= (SELECT start_date FROM min_date)
    AND date < to_date(sysdate())
)

SELECT
    ds.date,
    u.spot_dau,
    v.spot_volume,
    t.spot_txns,
    oi.open_interest
FROM date_spine ds
LEFT JOIN volume v USING (date)
LEFT JOIN users u USING (date)
LEFT JOIN transactions t USING (date)
LEFT JOIN oi USING (date)
