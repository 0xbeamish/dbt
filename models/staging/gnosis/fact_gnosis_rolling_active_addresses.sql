{{
    config(
        materialized="incremental",
        unique_key=["date"],
        snowflake_warehouse="GNOSIS",
        enabled=false,
    )
}}

{{ rolling_active_addresses("gnosis") }}
