{{
    config(
        materialized="incremental",
        unique_key = ["date", "reserve"],
        snowflake_warehouse="HYPURRFI",
    )
}}

{{ aave_deposits_borrows_int('hyperevm', '0xceCcE0EB9DD2Ef7996e01e25DD70e461F918A14b', '0x532Bb57DE005EdFd12E7d39a3e9BF8E8A8F544af')}}
