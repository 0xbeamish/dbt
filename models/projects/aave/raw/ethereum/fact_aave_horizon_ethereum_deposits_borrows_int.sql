{{
    config(
        materialized="incremental",
        unique_key = ["date", "reserve"],
        snowflake_warehouse="AAVE",
        database="aave",
        schema="raw",
        alias="fact_horizon_ethereum_deposits_borrows_int",
    )
}}

{# Horizon Pool: 0xAe05...32C8, Horizon PoolDataProvider: 0x83Cb...02F #}
{{ aave_deposits_borrows_int('ethereum', '0xAe05Cd22df81871bc7cC2a04BeCfb516bFe332C8', '0x83Cb1B4af26EEf6463aC20AFbAC9c0e2E017202F')}}
