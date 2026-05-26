{{
    config(
        materialized="view",
        snowflake_warehouse="COMMON",
        database="common",
        schema="raw",
        alias="fact_ccdata_spot_trades",
    )
}}

SELECT *
FROM {{ source("SNOWPIPE_DB", "FACT_CCDATA_SPOT_TRADES_V2") }}
