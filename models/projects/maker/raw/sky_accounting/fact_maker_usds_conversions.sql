{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="fact_maker_usds_conversions",
        unique_key=["transaction_hash", "event_index", "code"]
    )
}}

WITH usds_vat_moves AS (
    SELECT
        block_timestamp AS ts,
        transaction_hash AS hash,
        event_index,
        CASE 
            WHEN src_address = lower('0x3c0f895007ca717aa01c8693e59df1e8c3777feb') THEN dst_address 
            ELSE src_address 
        END AS address,
        (CASE
            WHEN src_address = lower('0x3c0f895007ca717aa01c8693e59df1e8c3777feb') -- USDS Join
            THEN -1
            ELSE 1
        END) * (rad) AS value
    FROM {{ ref('fact_vat_move') }}
    WHERE lower('0x3c0f895007ca717aa01c8693e59df1e8c3777feb') IN (src_address, dst_address) -- USDS Join
    AND rad != 0
    {% if is_incremental() %}
    AND block_timestamp >= (SELECT dateadd('day', -3, MAX(ts)) FROM {{ this }})
    {% endif %}
),

missing_usds_transfer AS (
    -- Missing TX in vat_move table - hardcoded from Dune query
    SELECT 
        block_timestamp AS ts,
        transaction_hash AS hash,
        event_index,
        lower('0x3c0f895007ca717aa01c8693e59df1e8c3777feb') AS address, -- placeholder
        CASE 
            WHEN from_address = lower('0x0000000000000000000000000000000000000000') THEN 1 -- Mint
            WHEN from_address = lower('0x3225737a9bbb6473cb4a45b7244aca2befdb276a') THEN -1 -- DAIUSDS CA
        END * (amount_native) AS value
    FROM {{ ref('fact_ethereum_token_transfers') }}
    WHERE transaction_hash = lower('0xebd26968dd86ac4f3bbb8fa4c5280bd44122e59ef9bfa9e57f3fdcc568a58510')
    AND contract_address = lower('0xdC035D45d973E3EC169d2276DDab16f1e407384F') -- USDS token
    AND from_address NOT IN (
        lower('0x1f2f10d1c40777ae1da742455c65828ff36df387'), -- JaredFromSubway
        lower('0xa3931d71877C0E7a3148CB7Eb4463524FEc27fbD')   -- DAIUSDS CA
    )
    {% if is_incremental() %}
    AND block_timestamp >= (SELECT dateadd('day', -3, MAX(ts)) FROM {{ this }})
    {% endif %}
),

usds_txs_combined AS (
    SELECT ts, hash, event_index, address, value FROM usds_vat_moves
    UNION ALL
    SELECT ts, hash, event_index, address, value FROM missing_usds_transfer
),

usds_flows_formatted AS (
    SELECT 
        ts, 
        hash,
        event_index,
        CASE 
            WHEN address = lower('0xf86141a5657cf52aeb3e30ebcca5ad3a8f714b89') AND value > 0 THEN 'Migrate DAI->USDS'
            WHEN address = lower('0xf86141a5657cf52aeb3e30ebcca5ad3a8f714b89') AND value < 0 THEN 'Migrate USDS->DAI'
            WHEN address = lower('0xa188eec8f81263234da3622a406892f3d630f98c') AND value > 0 THEN 'USDS PSM USDC->USDS'
            WHEN address = lower('0xa188eec8f81263234da3622a406892f3d630f98c') AND value < 0 THEN 'USDS PSM USDS->USDC'
            WHEN address = lower('0x3225737a9bbb6473cb4a45b7244aca2befdb276a') AND value > 0 THEN 'USDSJoin DAI->USDS'
            WHEN address = lower('0x3225737a9bbb6473cb4a45b7244aca2befdb276a') AND value < 0 THEN 'USDSJoin USDS->DAI'
            WHEN address = lower('0xce01c90de7fd1bcfa39e237fe6d8d9f569e8a6a3') AND value > 0 THEN 'Borrowed USDS (LockstageEngine)'
            WHEN address = lower('0xce01c90de7fd1bcfa39e237fe6d8d9f569e8a6a3') AND value < 0 THEN 'Repaid USDS (LockstageEngine)'
            ELSE 'USDS Flows'
        END AS descriptor,
        value
    FROM usds_txs_combined
    WHERE address NOT IN (
        lower('0xbf7111f13386d23cb2fba5a538107a73f6872bcf'), -- Splitter: Active (handled in sky_burns)
        lower('0xa3931d71877C0E7a3148CB7Eb4463524FEc27fbD')   -- Savings USDS (handled in ssr_flows)
    )
)

-- USDS flows (increase USDS liability)
SELECT 
    ts,
    hash,
    event_index,
    21121 AS code, -- USDS (non-interest bearing)
    value AS value,
    'USDS' AS token,
    descriptor
FROM usds_flows_formatted

UNION ALL

-- DAI flows (decrease DAI liability)  
SELECT 
    ts,
    hash,
    event_index,
    21120 AS code, -- DAI (non-interest bearing)
    -value AS value,
    'DAI' AS token,
    descriptor
FROM usds_flows_formatted