{{
    config(
        enabled=false,
        materialized="incremental",
        unique_key="unique_id",
        incremental_strategy="merge",
        snowflake_warehouse="MYX"
    )
}}


{{forward_filled_address_balances('bsc', 'myx', 'pool')}}
