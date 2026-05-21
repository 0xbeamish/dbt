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
    , dau as daus
    , daily_txns
FROM
    {{ ref('fact_pendle_optimism_daus_txns_silver') }}