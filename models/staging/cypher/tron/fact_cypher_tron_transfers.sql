-- Cypher card USDC/USDT stablecoin transfers on Tron.
-- Captures both inbound (to) and outbound (from) transfers involving Cypher's Tron wallet.
-- Tron address is base58-encoded (no lower() needed).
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
    from_address,
    to_address,
    'tron' as chain,
    symbol as token,
    transfer_volume
from {{ ref("fact_tron_stablecoin_transfers") }}
where
    (
        -- Cypher Tron settlement wallet
        to_address in (
            'TFnzFTX2QDTudC5NYhQytJNGvsr8nJBTKu'
        )
        or from_address in (
            'TFnzFTX2QDTudC5NYhQytJNGvsr8nJBTKu'
        )
    )
    and symbol in ('USDC', 'USDT')
    and date >= '2024-01-01'
    {% if is_incremental() %}
        and date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
