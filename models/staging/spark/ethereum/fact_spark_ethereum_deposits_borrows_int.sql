{{
    config(
        materialized="incremental",
        unique_key = ["date", "reserve"],
        snowflake_warehouse="SPARK",
    )
}}

{{ aave_deposits_borrows_int('ethereum', '0xC13e21B648A5Ee794902342038FF3aDAB66BE987', '0x542DBa469bdE58FAeE189ffB60C6b49CE60E0738')}}