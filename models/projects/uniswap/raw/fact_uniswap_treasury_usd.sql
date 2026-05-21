{{
    config(
        materialized="table",
        snowflake_warehouse="UNISWAP_SM",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

SELECT date, sum(usd_balance) as treasury_usd
FROM {{ ref('fact_uniswap_treasury_by_token') }}
GROUP BY 1