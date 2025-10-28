{{
    config(
        materialized="incremental",
        unique_key = ["date", "reserve"],
        snowflake_warehouse="AAVE",
        database="aave",
        schema="raw",
        alias="fact_v3_plasma_deposits_borrows_int",
    )
}}

{{ aave_deposits_borrows_int('plasma', '0x925a2A7214Ed92428B5b1B090F80b25700095e12', '0xc022B6c71c30A8Ad52Dac504eFA132d13D99d2D9')}}