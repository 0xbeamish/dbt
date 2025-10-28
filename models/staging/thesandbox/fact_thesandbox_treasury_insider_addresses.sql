{{
    config(
        materialized="incremental",
        unique_key="unique_id",
        snowflake_warehouse="THESANDBOX",
    )
}}

{{ forward_filled_address_balances('ethereum', 'thesandbox', 'treasury')}}