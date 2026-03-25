{{
    config(
        materialized="incremental",
        snowflake_warehouse="PLASMA",
        incremental_strategy="merge",
        unique_key=["tx_hash", "index"],
    )
}}

-- Plasma One card address: receives stablecoin inflows from card transactions
select
    tx_hash,
    index,
    date,
    from_address,
    'plasma' as chain,
    symbol as token,
    transfer_volume
from {{ ref("fact_plasma_stablecoin_transfers") }}
where
    lower(to_address) = '0xc7eda2b178c8488aa98dd1a3711566634d725268' -- Plasma one card inflow address
    {% if is_incremental() %}
        and date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
