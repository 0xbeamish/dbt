{{
    config(
        materialized="view",
        snowflake_warehouse="COMMON",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

SELECT *
FROM {{ source("SNOWPIPE_DB", "FACT_CCDATA_SPOT_TRADES_V2") }}
