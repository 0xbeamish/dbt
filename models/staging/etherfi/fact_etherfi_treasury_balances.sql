{{
    config(
        materialized="incremental",
        snowflake_warehouse="ETHERFI",
        unique_key=["unique_id"],
    )
}}

{{ forward_filled_address_balances('ethereum', 'etherfi', 'treasury') }}