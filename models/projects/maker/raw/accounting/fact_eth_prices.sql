{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

SELECT *
FROM {{ ref('fact_token_prices') }}
WHERE token = 'ETH'