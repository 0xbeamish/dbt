{{
    config(
        materialized="incremental",
        unique_key="unique_id",
        incremental_strategy="merge",
        snowflake_warehouse="STARGATE_MD",
    )
}}

{{ forward_filled_address_balances(
    artemis_application_id="stargate",
    type="pool",
    chain="avalanche"
)}}