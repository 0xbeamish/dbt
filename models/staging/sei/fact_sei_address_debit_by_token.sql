{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "event_index", "trace_index"],
        snowflake_warehouse="BALANCES_MD",
    )
}}

with debit_by_token as (
    -- Gas fee debits from transactions
    select
        from_hex as address,
        'eip155:1329:native' as contract_address,
        CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', block_time) as block_timestamp,
        (gas_used * gas_price / 1e18) * -1 as debit,
        hash_hex as tx_hash,
        -1 as trace_index,
        -1 as event_index
    from {{ source('sei_dune', 'transactions') }} as t
    where
        to_date(CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', block_time)) < to_date(sysdate())
        and from_hex <> lower('0x0000000000000000000000000000000000000000')
        {% if is_incremental() %}
            and CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', block_time)
            >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}

    union all

    -- Token transfer debits
    select
        max_by(from_address, block_timestamp) as address,
        max_by(contract_address, block_timestamp) as contract_address,
        max(block_timestamp) as block_timestamp,
        max_by(cast(amount_raw * -1 as float), block_timestamp) as debit,
        transaction_hash as tx_hash,
        -1 as trace_index,
        event_index
    from {{ ref('fact_sei_evm_token_transfers') }}
    where
        to_date(block_timestamp) < to_date(sysdate())
        and from_address <> lower('0x0000000000000000000000000000000000000000')
        {% if is_incremental() %}
            and block_timestamp
            >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}
    group by transaction_hash, trace_index, event_index

    union all

    -- Native transfer debits
    select
        from_address as address,
        contract_address,
        block_timestamp,
        amount * -1 as debit,
        tx_hash,
        trace_index,
        -1 as event_index
    from {{ ref('fact_sei_evm_native_transfers') }}
    where
        to_date(block_timestamp) < to_date(sysdate())
        and from_address <> lower('0x0000000000000000000000000000000000000000')
        and from_address <> to_address
        {% if is_incremental() %}
            and block_timestamp
            >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}
)
select * from debit_by_token
qualify row_number() over (
    partition by tx_hash, event_index, trace_index order by block_timestamp desc
) = 1
