-- Cypher card USDC/USDT stablecoin transfers on Solana.
-- Captures both inbound (to) and outbound (from) transfers involving Cypher's Solana wallet.
-- Solana address is base58-encoded (no lower() needed). Start date: 2024-07-01.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="CYPHER",
        incremental_strategy="merge",
        unique_key=["tx_hash", "index"],
    )
}}

select
    tx_hash,
    index,
    date,
    from_address,
    'solana' as chain,
    symbol as token,
    transfer_volume
from {{ ref("fact_solana_stablecoin_transfers") }}
where
    (
        -- Cypher Solana settlement wallet
        to_address in (
            'GQo7nhmqm3wj1Tmz3mtNv6jRGZkjjKD5JJBUVdqi6vmu'
        )
        or from_address in (
            'GQo7nhmqm3wj1Tmz3mtNv6jRGZkjjKD5JJBUVdqi6vmu'
        )
    )
    and symbol in ('USDC', 'USDT')
    and date >= '2024-07-01'
    {% if is_incremental() %}
        and date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
