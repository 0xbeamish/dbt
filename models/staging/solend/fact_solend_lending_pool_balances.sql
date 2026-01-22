{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        incremental_strategy="merge",
        snowflake_warehouse="SOLEND",
    )
}}

-- Raw forward-filled balances for Solend lending pools (available liquidity)
-- Stores output directly from macro without aggregation

{{ forward_filled_address_balances(
    chain='solana',
    artemis_application_id='solend',
    type='lending_pool'
) }}
