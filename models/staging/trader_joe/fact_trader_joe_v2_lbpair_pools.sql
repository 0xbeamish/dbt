{{
    config(
        materialized="table",
        snowflake_warehouse="TRADER_JOE",
    )
}}

-- Trader Joe V2 Liquidity Book Pool Registry
-- Aggregates LBPairCreated events from V2.0, V2.1, and V2.2 factories
-- Used for address labeling and TVL tracking

WITH v2_2_pairs_avalanche AS (
    SELECT
        LOWER(decoded_log:LBPair::string) AS address,
        LOWER(decoded_log:tokenX::string) AS token_x,
        LOWER(decoded_log:tokenY::string) AS token_y,
        decoded_log:binStep::int AS bin_step,
        block_timestamp AS created_at,
        tx_hash AS creation_tx,
        'v2.2' AS version,
        'avalanche' AS chain
    FROM {{ source('AVALANCHE_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE contract_address = LOWER('0xb43120c4745967fa9b93E79C149E66B0f2D6Fe0c')
    AND event_name = 'LBPairCreated'
),

v2_1_pairs_avalanche AS (
    SELECT
        LOWER(decoded_log:LBPair::string) AS address,
        LOWER(decoded_log:tokenX::string) AS token_x,
        LOWER(decoded_log:tokenY::string) AS token_y,
        decoded_log:binStep::int AS bin_step,
        block_timestamp AS created_at,
        tx_hash AS creation_tx,
        'v2.1' AS version,
        'avalanche' AS chain
    FROM {{ source('AVALANCHE_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE contract_address = LOWER('0x8e42f2F4101563bF679975178e880FD87d3eFd4e')
    AND event_name = 'LBPairCreated'
),

v2_0_pairs_avalanche AS (
    SELECT
        LOWER(decoded_log:LBPair::string) AS address,
        LOWER(decoded_log:tokenX::string) AS token_x,
        LOWER(decoded_log:tokenY::string) AS token_y,
        decoded_log:binStep::int AS bin_step,
        block_timestamp AS created_at,
        tx_hash AS creation_tx,
        'v2.0' AS version,
        'avalanche' AS chain
    FROM {{ source('AVALANCHE_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE contract_address = LOWER('0x6E77932A92582f504FF6c4BdbCef7Da6c198aEEf')
    AND event_name = 'LBPairCreated'
),

v2_2_pairs_arbitrum AS (
    SELECT
        LOWER(decoded_log:LBPair::string) AS address,
        LOWER(decoded_log:tokenX::string) AS token_x,
        LOWER(decoded_log:tokenY::string) AS token_y,
        decoded_log:binStep::int AS bin_step,
        block_timestamp AS created_at,
        tx_hash AS creation_tx,
        'v2.2' AS version,
        'arbitrum' AS chain
    FROM {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE contract_address = LOWER('0xb43120c4745967fa9b93E79C149E66B0f2D6Fe0c')
    AND event_name = 'LBPairCreated'
),

v2_1_pairs_arbitrum AS (
    SELECT
        LOWER(decoded_log:LBPair::string) AS address,
        LOWER(decoded_log:tokenX::string) AS token_x,
        LOWER(decoded_log:tokenY::string) AS token_y,
        decoded_log:binStep::int AS bin_step,
        block_timestamp AS created_at,
        tx_hash AS creation_tx,
        'v2.1' AS version,
        'arbitrum' AS chain
    FROM {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE contract_address = LOWER('0x8e42f2F4101563bF679975178e880FD87d3eFd4e')
    AND event_name = 'LBPairCreated'
),

v2_0_pairs_arbitrum AS (
    SELECT
        LOWER(decoded_log:LBPair::string) AS address,
        LOWER(decoded_log:tokenX::string) AS token_x,
        LOWER(decoded_log:tokenY::string) AS token_y,
        decoded_log:binStep::int AS bin_step,
        block_timestamp AS created_at,
        tx_hash AS creation_tx,
        'v2.0' AS version,
        'arbitrum' AS chain
    FROM {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE contract_address = LOWER('0x1886D09C9Ade0c5DB822D85D21678Db67B6c2982')
    AND event_name = 'LBPairCreated'
),

all_pairs AS (
    SELECT * FROM v2_2_pairs_avalanche
    UNION ALL
    SELECT * FROM v2_1_pairs_avalanche
    UNION ALL
    SELECT * FROM v2_0_pairs_avalanche
    UNION ALL
    SELECT * FROM v2_2_pairs_arbitrum
    UNION ALL
    SELECT * FROM v2_1_pairs_arbitrum
    UNION ALL
    SELECT * FROM v2_0_pairs_arbitrum
)

SELECT
    address,
    CONCAT('Trader Joe V2 (', version, ') LBPair: ', UPPER(SUBSTR(token_x, 3, 6)), '/', UPPER(SUBSTR(token_y, 3, 6))) AS name,
    'trader_joe' AS artemis_application_id,
    chain,
    NULL AS is_token,
    NULL AS is_fungible,
    'spot_pool' AS type,
    CURRENT_TIMESTAMP() AS last_updated,
    -- Additional metadata for reference
    token_x,
    token_y,
    bin_step,
    version,
    created_at,
    creation_tx
FROM all_pairs
WHERE address IS NOT NULL
ORDER BY chain, created_at DESC
