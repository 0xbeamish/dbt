{{
    config(
        materialized="incremental",
        unique_key = ["date", "reserve"],
        snowflake_warehouse="TYDRO",
    )
}}

{{ aave_deposits_borrows_int('ink', '0x2816cf15F6d2A220E789aA011D5EE4eB6c47FEbA', '0x4f221e5c0B7103f7e3291E10097de6D9e3BfC02d')}}
