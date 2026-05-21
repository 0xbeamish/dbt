{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ token_holders('ethereum', '0x7Fc66500c84A76Ad7e9c93437bFc5Ac33E2DDaE9', '2020-09-21')}}

