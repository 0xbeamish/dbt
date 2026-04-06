-- Holyheld card stablecoin transfers on Sonic.
-- Captures inbound transfers to Holyheld settlement addresses.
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
    index as event_index,
    date,
    from_address,
    'sonic' as chain,
    symbol as token,
    transfer_volume
from {{ ref("fact_sonic_stablecoin_transfers") }}
where
    -- Holyheld settlement addresses
    lower(to_address) in (
        '0x0146dca5ed7fac1dd53a2791089e109645732e1c',
        '0xc2c850faf8a7e11566b2e0e8edd91137d088087d'
    )
    and date >= '2025-01-01'
    {% if is_incremental() %}
        and date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
