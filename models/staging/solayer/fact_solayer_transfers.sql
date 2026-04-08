-- Solayer card settlement stablecoin transfers on Solana.
-- Captures inbound transfers to Solayer card settlement wallet.
-- If Solayer adds new settlement addresses, update the to_address filter below.
-- Solana address is base58-encoded (no lower() needed).
{{
    config(
        materialized="incremental",
        snowflake_warehouse="SOLAYER",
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
    -- Solayer settlement wallet (inbound only)
    to_address = '8eWNJYuALMkMPB24URhg8DYRtxccTUC22xLoTKwnNtUn'
    and date >= '2025-03-01' -- Solayer card launch date
    {% if is_incremental() %}
        and date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
