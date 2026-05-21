{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        enabled=False,
    )
}}


{{ flipside_lending_flashloan_fees('gnosis', 'aave-v3')}}
