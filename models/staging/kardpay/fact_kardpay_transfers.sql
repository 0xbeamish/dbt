-- KardPay card stablecoin transfers on Avalanche.
-- Captures inbound transfers to KardPay settlement address.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="KARDPAY",
        incremental_strategy="merge",
        unique_key=["tx_hash", "index"],
    )
}}

select
    tx_hash,
    index,
    date,
    from_address,
    'avalanche' as chain,
    symbol as token,
    transfer_volume
from {{ ref("fact_avalanche_stablecoin_transfers") }}
where
    -- KardPay settlement address (both inbound and outbound)
    (
        lower(to_address) in (
            '0xdb654089bf026aebc6c96d238f5ac6fcec586a58'
        )
        or lower(from_address) in (
            '0xdb654089bf026aebc6c96d238f5ac6fcec586a58'
        )
    )
    and date >= '2025-08-01'
    {% if is_incremental() %}
        and date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
