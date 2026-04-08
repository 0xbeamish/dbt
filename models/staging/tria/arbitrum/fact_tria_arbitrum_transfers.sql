-- Tria card stablecoin transfers on Arbitrum.
-- Captures inbound transfers to Tria settlement address from Tria proxy wallets only.
-- Proxy filter required: settlement address receives non-Tria traffic without it.
-- Note: from_address cast to variant due to type mismatch in fact_arbitrum_stablecoin_transfers.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="TRIA",
        incremental_strategy="merge",
        unique_key=["tx_hash", "index"],
    )
}}

select
    tx_hash,
    index,
    date,
    from_address::variant as from_address,
    'arbitrum' as chain,
    symbol as token,
    transfer_volume
from {{ ref("fact_arbitrum_stablecoin_transfers") }}
where
    -- Tria settlement address (shared across all EVM chains)
    lower(to_address) = '0xae51564961886aee70941d69a4f5968c96007200'
    -- Only include transfers from Tria-registered proxy wallets
    and lower(from_address) in (select proxy_address from {{ ref("fact_tria_proxies") }} where chain = 'arbitrum')
    and date >= '2025-06-01' -- Tria card launch date
    {% if is_incremental() %}
        and date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
