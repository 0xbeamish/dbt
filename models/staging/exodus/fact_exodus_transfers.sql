-- Exodus card stablecoin transfers on Solana.
-- Captures inbound transfers to Exodus settlement wallet.
-- The Exodus program (EKCB8YdZvLZfWGFtsjmu2LUZNeXoybxBUVSQJJxt1v5k) routes USDC/USDT
-- through SPL Token transfers to vault token accounts owned by this wallet.
-- Solana address is base58-encoded (no lower() needed).
{{
    config(
        materialized="incremental",
        snowflake_warehouse="EXODUS",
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
    -- Exodus settlement wallet (owner of USDC/USDT vault token accounts)
    to_address in (
        'BHEKb1J4oRJP3A8XTCgvB9opPDGD5L9wDQPpUf3oPK1N'
    )
    and date >= '2025-04-01' -- data quality boundary: Exodus card launch
    {% if is_incremental() %}
        and date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
