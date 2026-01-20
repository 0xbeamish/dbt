{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        incremental_strategy="merge",
        snowflake_warehouse="TRON_TVL_SM",
    )
}}

-- SunSwap V3 TVL calculation using on-chain balance tracking
-- Uses forward_filled_address_balances macro to get daily balances for all V3 pool addresses


{{ forward_filled_address_balances('tron', 'sunswap', 'spot_pool') }}
