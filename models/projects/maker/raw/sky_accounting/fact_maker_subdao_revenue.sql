{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="fact_maker_subdao_revenues",
        unique_key=["transaction_hash", "event_index", "code"]
    )
}}

WITH spark_subdao_flows AS (
    SELECT 
        block_timestamp AS ts,
        transaction_hash AS hash,
        event_index,
        CASE 
            WHEN from_address = lower('0x3300f198988e4C9C63F75dF86De36421f06af8c4') THEN -1
            ELSE 1
        END * amount_native AS value,
        'Spark SubDAO Treasury' AS descriptor,
        31810 AS allocation_code, -- Spark subDAO Allocation
        21121 AS usds_code       -- USDS (non-interest bearing)
    FROM {{ ref('fact_ethereum_token_transfers') }}
    WHERE contract_address = lower('0xdC035D45d973E3EC169d2276DDab16f1e407384F') -- USDS token
    AND (
        from_address = lower('0x3300f198988e4C9C63F75dF86De36421f06af8c4') OR 
        to_address = lower('0x3300f198988e4C9C63F75dF86De36421f06af8c4')
    )
    {% if is_incremental() %}
    AND block_timestamp >= (SELECT dateadd('day', -3, MAX(ts)) FROM {{ this }})
    {% endif %}
),

grove_subdao_flows AS (
    SELECT 
        block_timestamp AS ts,
        transaction_hash AS hash,
        event_index,
        CASE 
            WHEN from_address = lower('0x1369f7b2b38c76B6478c0f0E66D94923421891Ba') THEN -1
            ELSE 1
        END * amount_native AS value,
        'Grove SubDAO Treasury' AS descriptor,
        31811 AS allocation_code, -- Grove subDAO Allocation
        21121 AS usds_code       -- USDS (non-interest bearing)
    FROM {{ ref('fact_ethereum_token_transfers') }}
    WHERE contract_address = lower('0xdC035D45d973E3EC169d2276DDab16f1e407384F') -- USDS token
    AND (
        from_address = lower('0x1369f7b2b38c76B6478c0f0E66D94923421891Ba') OR 
        to_address = lower('0x1369f7b2b38c76B6478c0f0E66D94923421891Ba')
    )
    {% if is_incremental() %}
    AND block_timestamp >= (SELECT dateadd('day', -3, MAX(ts)) FROM {{ this }})
    {% endif %}
),

obex_subdao_flows AS (
    SELECT 
        block_timestamp AS ts,
        transaction_hash AS hash,
        event_index,
        CASE 
            WHEN from_address = lower('0x8be042581f581E3620e29F213EA8b94afA1C8071') THEN -1
            ELSE 1
        END * amount_native AS value,
        'Obex SubDAO Treasury' AS descriptor,
        31812 AS allocation_code, -- Obex subDAO Allocation  
        21121 AS usds_code       -- USDS (non-interest bearing)
    FROM {{ ref('fact_ethereum_token_transfers') }}
    WHERE contract_address = lower('0xdC035D45d973E3EC169d2276DDab16f1e407384F') -- USDS token
    AND (
        from_address = lower('0x8be042581f581E3620e29F213EA8b94afA1C8071') OR 
        to_address = lower('0x8be042581f581E3620e29F213EA8b94afA1C8071')
    )
    {% if is_incremental() %}
    AND block_timestamp >= (SELECT dateadd('day', -3, MAX(ts)) FROM {{ this }})
    {% endif %}
),

all_subdao_flows AS (
    SELECT ts, hash, event_index, value, descriptor, allocation_code, usds_code FROM spark_subdao_flows
    UNION ALL
    SELECT ts, hash, event_index, value, descriptor, allocation_code, usds_code FROM grove_subdao_flows  
    UNION ALL
    SELECT ts, hash, event_index, value, descriptor, allocation_code, usds_code FROM obex_subdao_flows
)

-- SubDAO allocations (revenue recognition)
SELECT
    ts,
    hash,
    event_index,
    allocation_code AS code,
    value AS value,
    'USDS' AS token,
    descriptor
FROM all_subdao_flows

UNION ALL

-- Corresponding USDS liability changes
SELECT
    ts,
    hash,
    event_index,
    usds_code AS code,
    -value AS value,
    'USDS' AS token,
    descriptor
FROM all_subdao_flows