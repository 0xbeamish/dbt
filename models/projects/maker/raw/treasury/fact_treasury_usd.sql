{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

with agg as(
    SELECT
        date,
        surplus as amount_usd
    FROM
        {{ ref('fact_system_surplus_dai') }}
    UNION ALL
    SELECT
        date,
        amount_usd
    FROM
        {{ ref('fact_treasury_mkr') }}
    UNION ALL
    SELECT
        date,
        amount_usd
    FROM
        {{ ref('fact_treasury_lp_balances') }}
)
SELECT
    date,
    SUM(amount_usd) AS treasury_usd
FROM
    agg
GROUP BY
    1
ORDER BY
    1 DESC