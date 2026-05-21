{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}


{{ flipside_lending_flashloan_fees('arbitrum', 'aave-v3')}}