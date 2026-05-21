
{{
    config(
        snowflake_warehouse="COMMON",
        database="RESULTS",
        schema="EZ_METRICS",
        materialized='table'
    )
}}


SELECT *
FROM {{ref("fact_coingecko_token_realtime_data")}}
