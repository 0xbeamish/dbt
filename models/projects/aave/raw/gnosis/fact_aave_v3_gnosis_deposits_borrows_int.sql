{{
    config(
        materialized="incremental",
        unique_key = ["date", "reserve"],
        snowflake_warehouse="AAVE",
        database="aave",
        schema="raw",
        alias="fact_v3_gnosis_deposits_borrows_int",
        enabled=false,
    )
}}

{{ aave_deposits_borrows_int('gnosis', '0xb50201558B00496A145fE76f7424749556E326D8', '0x7304979ec9E4EaA0273b6A037a31c4e9e5A75D16')}}
