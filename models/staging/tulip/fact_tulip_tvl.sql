{{
    config(
        materialized="incremental",
        unique_key="unique_id",
        incremental_strategy="merge",
        snowflake_warehouse="TULIP"
    )
}}

{{ forward_filled_address_balances(
    chain='solana',
    artemis_application_id='tulip',
    type='pool'
) }}
