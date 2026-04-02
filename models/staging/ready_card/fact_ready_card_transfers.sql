-- Ready card (Kulipa) USDC stablecoin transfers on Starknet.
-- Adapted from Dune query by @obchakevich_research (crypto card volume dashboard).
-- Captures inbound transfers to Ready/Kulipa settlement accounts.
-- Filters on Argent SESSION_MAGIC in transaction calldata to isolate card transactions.
-- See: https://github.com/argentlabs/argent-contracts-starknet/blob/1352198956f36fb35fa544c4e46a3507a3ec20e3/src/session/session.cairo#L26
--
-- Calldata is stored as an array of hex strings; we use LATERAL FLATTEN to search for the magic value.
-- Two USDC contracts: old (pre Oct 2025) and new (post Oct 2025 migration).
-- Old USDC uses data[] for from/to/value; new USDC uses keys[] for from/to and data[] for value.
-- Dune arrays are 1-indexed; Snowflake arrays are 0-indexed (Dune keys[1] = Snowflake keys[0]).
-- Note: uses pc_dbt_db.prod.varbinary_to_uint256 UDF for felt252 → decimal conversion.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="READY_CARD",
        incremental_strategy="merge",
        unique_key=["tx_hash", "event_index"],
    )
}}

-- Old USDC contract (pre migration, from 2024-11-01)
select distinct
    date_trunc('day', e.block_time) as date,
    e.data[0]::string as from_address,
    'starknet' as chain,
    'USDC' as token,
    pc_dbt_db.prod.varbinary_to_uint256(to_binary(e.data[2]::string, 'hex')) / 1e6 as transfer_volume,
    e.transaction_hash::string as tx_hash,
    e.event_index
from {{ source('starknet_dune', 'events') }} e
inner join {{ source('starknet_dune', 'transactions') }} t
    on e.transaction_hash = t.transaction_hash,
-- Flatten calldata array to check for Argent session-token magic value
lateral flatten(input => t.calldata) f
where
    -- Old USDC contract
    e.from_address = to_binary('053c91253bc9682c04929ca02ed00b3e423f6710d2ee7e0d5ebb06f3ecf368a8', 'hex')
    -- Transfer event selector
    and lower(e.keys[0]::string) = lower('0099cd8bde557814842a3121e8ddfd433a539b8c9f14bf31ebf108d12e6196e9')
    -- Kulipa settlement accounts ("to" field in data[1])
    and lower(e.data[1]::string) in (
        lower('01ed562f56c422befa5b4d15016e78b2aec8f86b5fcb2457b33d8c3481190f2a'), -- original settlement account
        lower('01b573d6ece97aea59d36cb453d22d89e77d30787bc5a82efdbeae3f8015e0c1')  -- added 2026-03-12
    )
    -- Argent SESSION_MAGIC in calldata array (hex decodes to ASCII "session-token")
    and lower(f.value::string) = '0000000000000000000000000000000000000073657373696f6e2d746f6b656e'
    and e.block_time >= date('2024-11-01')
    -- Redundant date filter on transactions to ensure partition pruning before LATERAL FLATTEN
    and t.block_time >= date('2024-11-01')
    {% if is_incremental() %}
        and date_trunc('day', e.block_time) >= (select dateadd('day', -3, max(date)) from {{ this }})
        and t.block_time >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}

union all

-- New USDC contract (post migration, from 2025-10-01)
select distinct
    date_trunc('day', e.block_time) as date,
    e.keys[1]::string as from_address,
    'starknet' as chain,
    'USDC' as token,
    pc_dbt_db.prod.varbinary_to_uint256(to_binary(e.data[0]::string, 'hex')) / 1e6 as transfer_volume,
    e.transaction_hash::string as tx_hash,
    e.event_index
from {{ source('starknet_dune', 'events') }} e
inner join {{ source('starknet_dune', 'transactions') }} t
    on e.transaction_hash = t.transaction_hash,
lateral flatten(input => t.calldata) f
where
    -- New USDC contract
    e.from_address = to_binary('033068f6539f8e6e6b131e6b2b814e6c34a5224bc66947c47dab9dfee93b35fb', 'hex')
    -- Transfer event selector
    and lower(e.keys[0]::string) = lower('0099cd8bde557814842a3121e8ddfd433a539b8c9f14bf31ebf108d12e6196e9')
    -- Kulipa settlement accounts ("to" field in keys[2])
    and lower(e.keys[2]::string) in (
        lower('01ed562f56c422befa5b4d15016e78b2aec8f86b5fcb2457b33d8c3481190f2a'), -- original settlement account
        lower('01b573d6ece97aea59d36cb453d22d89e77d30787bc5a82efdbeae3f8015e0c1')  -- added 2026-03-12
    )
    -- Argent SESSION_MAGIC in calldata array (hex decodes to ASCII "session-token")
    and lower(f.value::string) = '0000000000000000000000000000000000000073657373696f6e2d746f6b656e'
    and e.block_time >= date('2025-10-01')
    -- Redundant date filter on transactions to ensure partition pruning before LATERAL FLATTEN
    and t.block_time >= date('2025-10-01')
    {% if is_incremental() %}
        and date_trunc('day', e.block_time) >= (select dateadd('day', -3, max(date)) from {{ this }})
        and t.block_time >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
