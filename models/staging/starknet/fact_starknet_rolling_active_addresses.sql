{{
    config(
        materialized="incremental",
        unique_key=["date"],
        snowflake_warehouse='STARKNET'
    )
}}

{{ rolling_active_addresses("starknet") }}