{{
    config(
        materialized="incremental",
        unique_key="unique_id",
        snowflake_warehouse="JUSTSTABLE"
    )
}}

{{ forward_filled_address_balances('tron', 'juststable', 'pool') }}
