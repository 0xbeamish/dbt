{{
    config(
        materialized="incremental",
        unique_key="unique_id",
        incremental_strategy="merge",
        snowflake_warehouse="PANCAKESWAP_SM",
    )
}}

{{ forward_filled_address_balances(
    chain="ethereum",
    artemis_application_id="pancakeswap",
    type="treasury"
)}}
