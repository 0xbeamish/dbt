
{{
    config(
        snowflake_warehouse="COMMON",
        database="RESULTS",
        schema="EZ_METRICS",
        materialized='view'
    )
}}

SELECT 
    *
FROM {{ source("STABLECOINS", "stablecoin_metadata") }}
