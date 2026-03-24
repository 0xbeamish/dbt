{{
    config(
        materialized="incremental",
        snowflake_warehouse="KOLO",
        incremental_strategy="merge",
        unique_key=["tx_hash", "index"],
    )
}}

-- Kolo Card settlement addresses: these wallets receive funds from card
-- transactions (to_address) and forward settlements to their card issuer
-- (from_address). We capture both directions to measure total volume.
select
    tx_hash,
    index,
    date,
    'ethereum' as chain,
    symbol as token,
    transfer_volume
from {{ ref("fact_ethereum_stablecoin_transfers") }}
where
    (
        lower(to_address) in (
            '0x9d983bff3cb688270e7b85bcfdbebe69f7952751', -- Kolo settlement wallet
            '0x733ddaab8341affef7d625462cd0a363cd8a3207', -- Kolo settlement wallet
            '0x386d3d6216f89b6b22aab7caa04e65053c7e1966', -- Kolo settlement wallet
            '0x98965fbce47dcfd11ca61ec007c994bee4ed2246', -- Kolo settlement wallet
            '0x37920d57bfd3a67db111dd692cdd6857c8a0d32c'  -- Kolo settlement wallet
        )
        or lower(from_address) in (
            '0x9d983bff3cb688270e7b85bcfdbebe69f7952751',
            '0x733ddaab8341affef7d625462cd0a363cd8a3207',
            '0x386d3d6216f89b6b22aab7caa04e65053c7e1966',
            '0x98965fbce47dcfd11ca61ec007c994bee4ed2246',
            '0x37920d57bfd3a67db111dd692cdd6857c8a0d32c'
        )
    )
    and date >= '2024-06-13'
    {% if is_incremental() %}
        and date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
