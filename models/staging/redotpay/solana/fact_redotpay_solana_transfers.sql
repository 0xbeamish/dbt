{{
    config(
        materialized="incremental",
        snowflake_warehouse="REDOTPAY",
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
    to_address in (
        'DKC3fqC6KVYchAJykmouffriKi8bKh2oytvvcmnc94AN',
        'AVUbPESe87nx9DqhJp2Xi5x8omd4bT9TRod9dk2P31yD'
    )
    and date >= '2023-12-01'
    {% if is_incremental() %}
        and date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
