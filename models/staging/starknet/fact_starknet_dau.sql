{{
    config(
        materialized='table',
        snowflake_warehouse='STARKNET',
    )
}}

WITH outside_execution AS (
    SELECT
        BLOCK_TIME,
        CONTRACT_ADDRESS_HEX AS address,
        TRANSACTION_HASH_HEX AS tx_hash
    FROM {{ source("starknet_dune", "calls") }}
    WHERE ENTRY_POINT_SELECTOR_HEX IN (
        '0x007ec457cd7ed1630225a8328f826a29a327b19486f6b2882b4176545ebdbe3d',
        '0x034cc13b274446654ca3233ed2c1620d4c5d1d32fd20b47146a3371064bdc57d',
        '0x03dbc508ba4afd040c8dc4ff8a61113a7bcaf5eae88a6ba27b3c50578b3587e3',
        '0x023a8e1ef7245fc837e8a2e58f2fc37bea5fde3ffa1c9903012b45a5dcdacbb4',
        '0x028ce310950603c6fa1f9f90ffd090667efd8b42121027146811a97d56413cf5'
    )
    AND DATE_TRUNC('DAY', BLOCK_TIME) >= DATE('2024-01-01')
),
senders AS (
    SELECT
        BLOCK_TIME,
        SENDER_ADDRESS_HEX AS address,
        HASH_HEX AS tx_hash
    FROM {{ source("starknet_dune", "transactions") }}
    WHERE DATE_TRUNC('DAY', BLOCK_TIME) >= DATE('2024-01-01')
    AND HASH_HEX NOT IN (SELECT tx_hash FROM outside_execution)
),
unioned AS (
    SELECT BLOCK_TIME, address, tx_hash FROM outside_execution
    UNION ALL
    SELECT BLOCK_TIME, address, tx_hash FROM senders
)
SELECT
    BLOCK_TIME::date AS date,
    COUNT(DISTINCT address) AS dau
FROM unioned
GROUP BY 1
ORDER BY date DESC
