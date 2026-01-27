{{
    config(
        materialized='table',
        snowflake_warehouse='OPTIMISM_TVL_WH'
    )
}}

/*
Velodrome Pool Addresses on Optimism (V1, V2, and V3/Slipstream)
- Factory: 0x25CbdDb98b35ab1FF77413456B31EC81A6B6B746 (V1)
- Factory: 0xF1046053aa5682b4F9a81b5481394DA16BE5FF5a (V2)
- CLFactory: 0x548118C7E0B865C2CfA94D15EC86B666468ac758 (V3/Slipstream)
- CLFactory: 0xCc0bDDB707055e04e497aB22a59c2aF4391cd12F (V3/Slipstream)
- Data source: Optimism Flipside decoded event logs
- Events: PairCreated (V1), PoolCreated (V2/V3)

TVL Methodology:
- Track all pools created by V1, V2, and V3 (Slipstream/CL) factories
- DeFiLlama shows ~$30M Optimism TVL as of Jan 2026 (V2: ~$21M, V3: ~$9M)
*/

WITH v2_pools AS (
    SELECT
        DECODED_LOG:pool::string AS pool_address,
        DECODED_LOG:token0::string AS token0_address,
        DECODED_LOG:token1::string AS token1_address,
        DECODED_LOG:stable::boolean AS is_stable,
        block_timestamp,
        tx_hash
    FROM {{ source('OPTIMISM_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE LOWER(CONTRACT_ADDRESS) = LOWER('0xF1046053aa5682b4F9a81b5481394DA16BE5FF5a')
    AND EVENT_NAME = 'PoolCreated'
),

v1_pools AS (
    SELECT
        DECODED_LOG:pair::string AS pool_address,
        DECODED_LOG:token0::string AS token0_address,
        DECODED_LOG:token1::string AS token1_address,
        DECODED_LOG:stable::boolean AS is_stable,
        block_timestamp,
        tx_hash
    FROM {{ source('OPTIMISM_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE LOWER(CONTRACT_ADDRESS) = LOWER('0x25CbdDb98b35ab1FF77413456B31EC81A6B6B746')
    AND EVENT_NAME = 'PairCreated'
),

-- Velodrome Slipstream (V3) Concentrated Liquidity pools
v3_pools AS (
    SELECT
        DECODED_LOG:pool::string AS pool_address,
        DECODED_LOG:token0::string AS token0_address,
        DECODED_LOG:token1::string AS token1_address,
        FALSE AS is_stable,  -- CL pools don't have stable flag
        block_timestamp,
        tx_hash
    FROM {{ source('OPTIMISM_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE LOWER(CONTRACT_ADDRESS) IN (
        LOWER('0x548118C7E0B865C2CfA94D15EC86B666468ac758'),
        LOWER('0xCc0bDDB707055e04e497aB22a59c2aF4391cd12F')
    )
    AND EVENT_NAME = 'PoolCreated'
)

SELECT
    LOWER(pool_address) AS pool_address,
    LOWER(token0_address) AS token0_address,
    LOWER(token1_address) AS token1_address,
    is_stable,
    'v2' AS version,
    block_timestamp,
    tx_hash
FROM v2_pools

UNION ALL

SELECT
    LOWER(pool_address) AS pool_address,
    LOWER(token0_address) AS token0_address,
    LOWER(token1_address) AS token1_address,
    is_stable,
    'v1' AS version,
    block_timestamp,
    tx_hash
FROM v1_pools

UNION ALL

SELECT
    LOWER(pool_address) AS pool_address,
    LOWER(token0_address) AS token0_address,
    LOWER(token1_address) AS token1_address,
    is_stable,
    'v3' AS version,
    block_timestamp,
    tx_hash
FROM v3_pools
