-- Holyheld card stablecoin transfers on Solana.
-- Captures inbound transfers to Holyheld settlement wallets.
-- Solana addresses are base58-encoded (no lower() needed).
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
    'solana' as chain,
    symbol as token,
    transfer_volume
from {{ ref("fact_solana_stablecoin_transfers") }}
where
    -- Holyheld Solana settlement wallets
    to_address in (
        'AoUWt1ZnDcYqig6vyRpD2dPj2MhKNE7tHGqPoCYQR4EL',
        '45AGgVKtGbZGX6FPeNcLi2QTYy3yGWdo6q2CFoiHuKkf'
    )
    and date >= '2025-04-01'
    {% if is_incremental() %}
        and date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
