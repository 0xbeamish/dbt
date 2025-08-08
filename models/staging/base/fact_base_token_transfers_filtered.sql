{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "index"],
        snowflake_warehouse="BASE_LG",
        incremental_strategy="merge"
    )
}}

WITH transfers as (
    select 
        block_timestamp,
        block_number,
        transaction_hash as tx_hash,
        event_index as index,
        from_address,
        to_address,
        amount_native as amount,
        contract_address as token_address,
        amount as amount_usd
    from {{ ref("fact_base_token_transfers") }}
    where to_address != from_address 
        and lower(from_address) != lower('0x0000000000000000000000000000000000000000')
        and lower(to_address) != lower('0x0000000000000000000000000000000000000000')
        {% if is_incremental() %} 
            and block_timestamp >= (
                select dateadd('day', -3, max(block_timestamp))
                from {{ this }}
            )
        {% endif %}
),

filtered_transfers as (
    {{ get_token_transfers_filtered_v2(
        chain='base', 
        transfers_table='transfers', 
        limit_number=1000, 
        blacklist=(
            "0xbcbc8cb4d1e8ed048a6276a5e94a3e952660bcbc",
            "0xfe0c0b15798b8c9107cd4aa556a87eb031263e8b",
            "0x54b659832f59c24cec0e4a2cd193377f1bcefc3c"
        )
    )
    }}
)

SELECT 
    block_timestamp,
    block_number,
    tx_hash,
    index,
    token_address,
    from_address,
    to_address,
    amount,
    amount_usd
FROM filtered_transfers
