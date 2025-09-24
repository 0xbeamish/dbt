{{
    config(
        materialized="incremental",
        unique_key = ["date", "reserve"],
        snowflake_warehouse="AAVE",
        database="aave",
        schema="raw",
        alias="fact_v3_base_deposits_borrows_int",
    )
}}

{{ aave_deposits_borrows_int('base', '0xA238Dd80C259a72e81d7e4664a9801593F98d1c5', '0x5731a04B1E775f0fdd454Bf70f3335886e9A96be')}}