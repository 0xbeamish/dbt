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
    , daus
    , daily_txns
FROM {{ref('fact_pendle_daus_txns_silver')}}
where date < to_date(sysdate())