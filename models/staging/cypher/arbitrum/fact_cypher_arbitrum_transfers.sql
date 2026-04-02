-- Cypher card USDC/USDT stablecoin transfers on Arbitrum.
-- Captures both inbound (to) and outbound (from) transfers involving Cypher settlement wallets.
-- Note: from_address cast to variant due to type mismatch in fact_arbitrum_stablecoin_transfers.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="CYPHER",
        incremental_strategy="merge",
        unique_key=["tx_hash", "index", "token"],
    )
}}

select
    tx_hash,
    index,
    date,
    from_address::variant as from_address,
    to_address,
    'arbitrum' as chain,
    symbol as token,
    transfer_volume
from {{ ref("fact_arbitrum_stablecoin_transfers") }}
where
    (
        -- Cypher EVM settlement wallets (shared across all EVM chains)
        lower(to_address) in (
            '0xcfdab76b36b33da54c08314a9f265588b67170dc',
            '0xcccd218a58b53c67fc17d8c87cb90d83614e35fd',
            '0x3cb7367ac1e6a439da1f1717f8055f02e3c9d56e',
            '0x154e719d0513b015194b8c6977e524508bb35276',
            '0x3fe1f351d4ba5f2e641325cdf73799868c13a085'
        )
        or lower(from_address) in (
            '0xcfdab76b36b33da54c08314a9f265588b67170dc',
            '0xcccd218a58b53c67fc17d8c87cb90d83614e35fd',
            '0x3cb7367ac1e6a439da1f1717f8055f02e3c9d56e',
            '0x154e719d0513b015194b8c6977e524508bb35276',
            '0x3fe1f351d4ba5f2e641325cdf73799868c13a085'
        )
    )
    and symbol in ('USDC', 'USDT')
    and date >= '2024-01-01'
    {% if is_incremental() %}
        and date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
