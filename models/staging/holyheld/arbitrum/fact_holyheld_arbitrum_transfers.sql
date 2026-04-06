-- Holyheld card transfers on Arbitrum.
-- Uses raw Flipside ez_token_transfers with exact contract addresses from Dune query.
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
    'arbitrum' as chain,
    symbol as token,
    "AMOUNT" as transfer_volume
from {{ source('ARBITRUM_FLIPSIDE', 'ez_token_transfers') }}
where
    -- Holyheld settlement addresses
    lower(to_address) in (
        '0x0146dca5ed7fac1dd53a2791089e109645732e1c',
        '0xc2c850faf8a7e11566b2e0e8edd91137d088087d'
    )
    -- Tracked stablecoins: USDC (6), bridged USDC (6), agEUR (18)
    and lower(contract_address) in (
        '0xaf88d065e77c8cc2239327c5edb3a432268e5831',
        '0xff970a61a04b1ca14834a43f5de4533ebddb5cc8',
        '0xfa5ed56a203466cbbc2430a43c66b9d8723528e7'
    )
    and block_timestamp >= date('2023-03-14')
    {% if is_incremental() %}
        and block_timestamp::date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
