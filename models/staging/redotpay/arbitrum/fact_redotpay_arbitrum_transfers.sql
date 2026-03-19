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
    from_address::variant as from_address,
    'arbitrum' as chain,
    symbol as token,
    transfer_volume
from {{ ref("fact_arbitrum_stablecoin_transfers") }}
where
    lower(to_address) in (
        '0x84c0e85a8aeb537c5b12cc5d9cd168bfe3390673',
        '0x52f21bcaff74d50bf500a87aebab0536c3d29730',
        '0xc8622c47939b45149ac8c0ef5f68e1cc30b55d66',
        '0x0f0594020c76bc8311a5234966d1f81547aca6b0',
        '0x3ba1be1619e9c93c861a6eb252974274f75b72aa',
        '0x52c2c50c9907b57cb283507bc6d3433f586df324',
        '0x246ad14ce08fd305f488cc5f073cc40f7111c2de'
    )
    and date >= '2023-12-01'
    {% if is_incremental() %}
        and date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
