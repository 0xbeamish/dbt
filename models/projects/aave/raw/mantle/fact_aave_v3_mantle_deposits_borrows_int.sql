{{
    config(
        materialized="incremental",
        unique_key = ["date", "reserve"],
        snowflake_warehouse="AAVE",
        database="aave",
        schema="raw",
        alias="fact_v3_mantle_deposits_borrows_int",
    )
}}

{{ aave_deposits_borrows_int('mantle', '0x458F293454fE0d67EC0655f3672301301DD51422', '0x719755fC1ACf2f9079B0Cbc56e23712c09Ab8626')}}