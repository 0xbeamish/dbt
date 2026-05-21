{{
    config(
        materialized="incremental",
        unique_key = ["date", "reserve"],
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ aave_deposits_borrows_int('linea', '0xc47b8C00b0f69a36fa203Ffeac0334874574a8Ac', '0x812E7c19421D9f41A6DDCF047d5cc2dE2Ca5Bfa2')}}