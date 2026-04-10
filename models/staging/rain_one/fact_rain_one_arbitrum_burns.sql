{{
    config(
        materialized="incremental",
        snowflake_warehouse="RAIN_ONE",
        unique_key="date",
        incremental_strategy="merge",
    )
}}

{#
    Rain.one (prediction markets protocol) buy-and-burn tracking on Arbitrum.

    Addresses:
    - 0x25118290e6A5f4139381D072181157035864099d: RAIN token (ERC-20 proxy, ERC-1967 upgradeable)
    - 0x0000000000000000000000000000000000000000: Zero address (burn destination)

    The protocol buys RAIN on the open market and burns it by sending to the zero address.
    Burns are detected as Transfer events where to_address is the zero address.
#}

with burns as (
    select
        date(block_timestamp) as date,
        sum(amount_precise) as burns_native
    from {{ source("ARBITRUM_FLIPSIDE", "ez_token_transfers") }}
    where
        lower(contract_address) = lower('0x25118290e6A5f4139381D072181157035864099d')
        and lower(to_address) = '0x0000000000000000000000000000000000000000'
        {% if is_incremental() %}
            and block_timestamp >= (
                select dateadd('day', -3, max(date))
                from {{ this }}
            )
        {% endif %}
    group by 1
)

select
    date,
    coalesce(burns_native, 0) as burns_native
from burns
