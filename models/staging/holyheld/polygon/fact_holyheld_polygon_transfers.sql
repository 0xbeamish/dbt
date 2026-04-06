-- Holyheld card transfers on Polygon.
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
    'polygon' as chain,
    symbol as token,
    "AMOUNT" as transfer_volume
from {{ source('POLYGON_FLIPSIDE', 'ez_token_transfers') }}
where
    -- Holyheld settlement addresses
    lower(to_address) in (
        '0x0146dca5ed7fac1dd53a2791089e109645732e1c',
        '0xc2c850faf8a7e11566b2e0e8edd91137d088087d'
    )
    -- Tracked stablecoins: USDC (6), bridged USDC (6), EURS (2)
    and lower(contract_address) in (
        '0x3c499c542cef5e3811e1192ce70d8cc03d5c3359',
        '0x2791bca1f2de4661ed88a30c99a7a9449aa84174',
        '0xe111178a87a3bff0c8d18decba5798827539ae99'
    )
    and block_timestamp >= date('2023-03-14')
    {% if is_incremental() %}
        and block_timestamp::date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
