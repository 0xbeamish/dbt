{{
    config(
        materialized="incremental",
        unique_key=["date"],
        snowflake_warehouse='MONAD'
    )
}}

{{ rolling_active_addresses("monad", "_v2") }}