-- Holyheld card transfers on Optimism.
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
    'optimism' as chain,
    symbol as token,
    "AMOUNT" as transfer_volume
from {{ source('OPTIMISM_FLIPSIDE', 'ez_token_transfers') }}
where
    -- Holyheld settlement addresses
    lower(to_address) in (
        '0x0146dca5ed7fac1dd53a2791089e109645732e1c',
        '0xc2c850faf8a7e11566b2e0e8edd91137d088087d'
    )
    -- Tracked stablecoins: bridged USDC (6), USDC (6)
    and lower(contract_address) in (
        '0x7f5c764cbc14f9669b88837ca1490cca17c31607',
        '0x0b2c639c533813f4aa9d7837caf62653d097ff85'
    )
    and block_timestamp >= date('2023-03-14')
    {% if is_incremental() %}
        and block_timestamp::date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
