{{
    config(
        materialized="table",
        snowflake_warehouse="UNISWAP_SM",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ token_holders('ethereum', '0x1f9840a85d5aF5bf1D1762F925BDADdC4201F984', '2020-09-14')}}
