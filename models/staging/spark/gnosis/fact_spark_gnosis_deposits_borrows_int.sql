{{
    config(
        materialized="incremental",
        unique_key = ["date", "reserve"],
        snowflake_warehouse="SPARK",
        enabled=false,
    )
}}

{{ aave_deposits_borrows_int('gnosis', '0x2Dae5307c5E3FD1CF5A72Cb6F698f915860607e0', '0x2Fc8823E1b967D474b47Ae0aD041c2ED562ab588')}}
