{{
    config(
        materialized="incremental",
        snowflake_warehouse="RAYDIUM",
        unique_key='unique_id'
    )
}}

{{
    forward_filled_address_balances(
        chain='solana',
        artemis_application_id='raydium',
        type='spot_pool'
    )
}}