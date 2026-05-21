{{
    config(
        materialized="view",
        snowflake_warehouse="PENDLE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

SELECT * FROM {{ ref("fact_pendle_trades") }}