-- Holyheld card transfers on BSC.
-- Uses raw Flipside ez_token_transfers with exact contract addresses from Dune query.
-- BSC stablecoins use 18 decimals (Flipside's amount column handles this).
{{
    config(
        materialized="incremental",
        snowflake_warehouse="HOLYHELD",
        incremental_strategy="merge",
        unique_key=["tx_hash", "event_index"],
    )
}}

select
    tx_hash,
    event_index,
    block_timestamp::date as date,
    from_address,
    'bsc' as chain,
    symbol as token,
    "AMOUNT" as transfer_volume
from {{ source('BSC_FLIPSIDE', 'ez_token_transfers') }}
where
    -- Holyheld settlement addresses
    lower(to_address) in (
        '0x0146dca5ed7fac1dd53a2791089e109645732e1c',
        '0xc2c850faf8a7e11566b2e0e8edd91137d088087d'
    )
    -- Tracked stablecoins: USDC (18), USDT (18)
    and lower(contract_address) in (
        '0x8ac76a51cc950d9822d68b83fe1ad97b32cd580d',
        '0x55d398326f99059ff775485246999027b3197955'
    )
    and block_timestamp >= date('2024-08-01')
    {% if is_incremental() %}
        and block_timestamp::date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
