-- Holyheld card transfers on Ethereum.
-- Uses raw Flipside ez_token_transfers with exact contract addresses from Dune query
-- for accuracy (our stablecoin tables miss some transfers for USDT/EURA/EURS).
-- Excludes internal transfers from 0x55FE002aefF02F77364de339a1292923A15844B8.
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
    'ethereum' as chain,
    symbol as token,
    "AMOUNT" as transfer_volume
from {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
where
    -- Holyheld settlement addresses
    lower(to_address) in (
        '0x0146dca5ed7fac1dd53a2791089e109645732e1c',
        '0xc2c850faf8a7e11566b2e0e8edd91137d088087d'
    )
    -- Exclude internal transfer address
    and lower(from_address) != '0x55fe002aeff02f77364de339a1292923a15844b8'
    -- Tracked stablecoins: USDC (6), USDT (6), EURC (6), EURA (18), EURS (2)
    and lower(contract_address) in (
        '0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48',
        '0xdac17f958d2ee523a2206206994597c13d831ec7',
        '0x1abaea1f7c830bd89acc67ec4af516284b1bc33c',
        '0x1a7e4e63778b4f12a199c062f3efdd288afcbce8',
        '0xdb25f211ab05b1c97d595516f45794528a807ad8'
    )
    and block_timestamp >= date('2023-03-14')
    {% if is_incremental() %}
        and block_timestamp::date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
