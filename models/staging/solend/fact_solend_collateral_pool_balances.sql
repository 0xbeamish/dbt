{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        incremental_strategy="merge",
        snowflake_warehouse="ANALYTICS_XL",
    )
}}

-- Raw forward-filled balances for Solend collateral pools (borrowed amounts)
-- Stores output directly from macro without aggregation

{{ forward_filled_address_balances(
    chain='solana',
    artemis_application_id='solend',
    type='collateral_pool'
) }}
