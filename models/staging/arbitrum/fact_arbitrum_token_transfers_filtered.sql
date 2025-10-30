{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "index"],
        snowflake_warehouse="ARBITRUM_LG",
        incremental_strategy="merge"
    )
}}

WITH transfers as (
    select 
        block_timestamp,
        block_number,
        tx_hash,
        event_index as index,
        from_address,
        to_address,
        amount_precise as amount,
        contract_address as token_address,
        amount_usd
    from {{ source('ARBITRUM_FLIPSIDE', 'ez_token_transfers') }}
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
        chain='arbitrum', 
        transfers_table='transfers', 
        limit_number=1000, 
        blacklist=(
            "0xed3fb761414da74b74f33e5c5a1f78104b188dfc",
            "0x7c82a23b4c48d796dee36a9ca215b641c6a8709d",
            "0x346c574c56e1a4aaa8dc88cda8f7eb12b39947ab",
            "0x771146816a0c7d74daf652252d646ab0bff7c21a",
            "0xdfb8be6f8c87f74295a87de951974362cedcfa30"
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
