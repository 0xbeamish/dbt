-- Holyheld card transfers on Avalanche.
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
    'avalanche' as chain,
    symbol as token,
    "AMOUNT" as transfer_volume
from {{ source('AVALANCHE_FLIPSIDE', 'ez_token_transfers') }}
where
    -- Holyheld settlement addresses
    lower(to_address) in (
        '0x0146dca5ed7fac1dd53a2791089e109645732e1c',
        '0xc2c850faf8a7e11566b2e0e8edd91137d088087d'
    )
    -- Tracked stablecoins: USDC (6), EURC (6)
    and lower(contract_address) in (
        '0xb97ef9ef8734c71904d8002f8b6bc66dd9c48a6e',
        '0xc891eb4cbdeff6e073e859e987815ed1505c2acd'
    )
    and block_timestamp >= date('2023-03-14')
    {% if is_incremental() %}
        and block_timestamp::date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
