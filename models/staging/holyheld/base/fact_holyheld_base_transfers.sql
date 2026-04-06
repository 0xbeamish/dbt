-- Holyheld card transfers on Base.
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
    'base' as chain,
    symbol as token,
    "AMOUNT" as transfer_volume
from {{ source('BASE_FLIPSIDE', 'ez_token_transfers') }}
where
    -- Holyheld settlement addresses
    lower(to_address) in (
        '0x0146dca5ed7fac1dd53a2791089e109645732e1c',
        '0xc2c850faf8a7e11566b2e0e8edd91137d088087d'
    )
    -- Tracked stablecoins: USDbC (6), EURC (6), USDC (6)
    and lower(contract_address) in (
        '0xd9aaec86b65d86f6a7b5b1b0c42ffa531710b6ca',
        '0x60a3e35cc302bfa44cb288bc5a4f316fdb1adb42',
        '0x833589fcd6edb6e08f4c7c32d4f71b54bda02913'
    )
    and block_timestamp >= date('2023-03-14')
    {% if is_incremental() %}
        and block_timestamp::date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
