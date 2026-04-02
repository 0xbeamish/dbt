-- Exa App card stablecoin transfers on Base.
-- Captures inbound transfers to Exa App settlement addresses.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="EXA_APP",
        incremental_strategy="merge",
        unique_key=["tx_hash", "index"],
    )
}}

select
    tx_hash,
    index,
    date,
    from_address,
    'base' as chain,
    symbol as token,
    transfer_volume
from {{ ref("fact_base_stablecoin_transfers") }}
where
    -- Exa App settlement addresses (same across all chains)
    lower(to_address) in (
        '0x3a73880ff21abf9ca9f80b293570a3cbd846efc5',
        '0x471e5f3428d5c50543072c817a9d0ccba8ed7d5f'
    )
    {% if is_incremental() %}
        and date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
