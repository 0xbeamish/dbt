{{
    config(
        materialized="incremental",
        unique_key=["date"],
    
        enabled=false,)
}}

{{ rolling_active_addresses("blast", "_v2") }}