{{
    config(
        materialized="view",
        snowflake_warehouse="PENDLE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}


SELECT
    date
    , chain
    , token
    , amt_pendle as token_incentives_native
    , amt_usd as token_incentives
FROM
    {{ref('fact_pendle_token_incentives_by_chain_silver')}}