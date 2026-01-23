{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "trace_index"],
        snowflake_warehouse="SEI"
    )
}}

with
    prices as ({{ get_coingecko_price_with_latest('sei-network') }})
    , native_transfers as (
        -- Native Transfers from traces
        select
            CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', block_time) as block_timestamp
            , block_number
            , tx_hash_hex as tx_hash
            , tx_index as transaction_index
            , row_number() over (partition by tx_hash_hex order by trace_address) as trace_index
            , from_hex as from_address
            , to_hex as to_address
            , value::float as amount_raw
            , value::float / 1e18 as amount_native
        from {{ source('sei_dune', 'traces') }}
        where success = TRUE
            and call_type not in ('delegatecall', 'staticcall')
            and value > 0
        {% if is_incremental() %}
            and CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', block_time) >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}

        union all

        -- Gas fees paid (debit from sender to null address)
        select
            CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', block_time) as block_timestamp
            , block_number
            , hash_hex as tx_hash
            , index as transaction_index
            , -1 as trace_index
            , from_hex as from_address
            , '0x0000000000000000000000000000000000000000' as to_address
            , gas_used::float * gas_price::float as amount_raw
            , gas_used::float * gas_price::float / 1e18 as amount_native
        from {{ source('sei_dune', 'transactions') }}
        {% if is_incremental() %}
            where CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', block_time) >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}
    )

select
    block_timestamp
    , block_number
    , tx_hash
    , transaction_index
    , trace_index
    , 'eip155:1329:native' as contract_address
    , from_address
    , to_address
    , amount_raw
    , amount_native as amount
    , amount_native * price as amount_usd
    , price
from native_transfers
left join prices
    on native_transfers.block_timestamp::date = prices.date
where block_timestamp::date < to_date(sysdate())
    and amount_raw > 0
