{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "event_index"],
        snowflake_warehouse="AAVE",
    )
}}

with atoken_transfers as (
    select
        block_timestamp
        , tx_hash
        , event_index
        , case
            when contract_address = lower('0xFa82580c16A31D0c1bC632A36F82e83EfEF3Eec0') then 'aave_v3'
            when contract_address = lower('0xE3190143Eb552456F88464662f0c0C4aC67A77eB') then 'aave_horizon'
        end as pool
        , decoded_log:from::string as from_address
        , decoded_log:to::string as to_address
        , decoded_log:value::float / 1e18 as amount
    from {{ source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs') }}
    where contract_address in (
        lower('0xFa82580c16A31D0c1bC632A36F82e83EfEF3Eec0'),
        lower('0xE3190143Eb552456F88464662f0c0C4aC67A77eB')
    )
    and event_name = 'Transfer'
    {% if is_incremental() %}
        and block_timestamp > (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
    {% endif %}
)

select * from atoken_transfers
