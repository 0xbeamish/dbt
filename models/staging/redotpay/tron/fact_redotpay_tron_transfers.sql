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
    'tron' as chain,
    symbol as token,
    transfer_volume
from {{ ref("fact_tron_stablecoin_transfers") }}
where
    to_address in (
        'TBrB7UjJJwHCYCL78cXTYWsSgWtjyBkAEn',
        'TPAe3S3X2dZ32zgXcG3ZzjZMK9h4dq3uKP',
        'THQj8UoYDJqs3UWKRv1GeNxifLu18MCahC',
        'TUijte4BmpKj95GvSZCeVxHNVZovxVmRwe'
    )
    and date >= '2023-12-01'
    {% if is_incremental() %}
        and date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
