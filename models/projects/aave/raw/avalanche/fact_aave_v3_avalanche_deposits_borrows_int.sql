{{
    config(
        materialized="incremental",
        unique_key = ["date", "reserve"],
        snowflake_warehouse="AAVE",
        database="aave",
        schema="raw",
        alias="fact_v3_avalanche_deposits_borrows_int",
    )
}}

{{ aave_deposits_borrows_int('avalanche', '0x794a61358D6845594F94dc1DB02A252b5b4814aD', '0x8145eddDf43f50276641b55bd3AD95944510021E')}}