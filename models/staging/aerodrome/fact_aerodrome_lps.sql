{{
    config(
        materialized='table',
        snowflake_warehouse='AERODROME'
    )
}}

WITH v1_pools AS (
    SELECT DISTINCT pool_address
    FROM {{ ref('fact_aerodrome_v1_swaps') }}
)

-- don't I just need to find all unique LPs per day? Don't need to worry about ordering right? If they were an LP for a portion of that day they should be included
, v1_min_date_per_lp AS (
    SELECT 
        DATE(MIN(block_timestamp)) AS min_date
        , address AS v1_liquidity_provider
    FROM {{ ref('fact_base_address_balances_by_token') }}
    WHERE contract_address IN (SELECT pool_address FROM v1_pools)
        AND balance_token > 0
    GROUP BY 2
)

, v2_lp_nft_transfers AS (
    SELECT 
        block_timestamp
        , decoded_log:"from"::VARCHAR AS from_address
        , decoded_log:"to"::VARCHAR AS to_address
        , decoded_log:"tokenId"::INT AS token_id
    FROM {{ source('BASE_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE contract_address = LOWER('0x827922686190790b37229fd06084350E74485b72') -- slipstream CL Liquidity Position NFT contract
    AND topic_0 = '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef' -- transfer event
)

-- find min date each lp received each LP position token_id
, v2_min_date_per_token_id AS (
    SELECT 
        MIN(block_timestamp) AS min_date 
        , token_id
        , to_address
    FROM v2_lp_nft_transfers
    WHERE to_address != '0x0000000000000000000000000000000000000000'
    GROUP BY 2, 3
)

-- then across all liquidity positions, find the min date
, v2_min_date_per_lp AS (
    SELECT 
        DATE(MIN(min_date)) AS min_date 
        , to_address AS v2_liquidity_provider
    FROM v2_min_date_per_token_id
    GROUP BY 2
)

SELECT 
    min_date 
    , v2_liquidity_provider AS liquidity_provider
FROM v2_min_date_per_lp
UNION 
SELECT 
    min_date 
    , v1_liquidity_provider AS liquidity_provider
FROM v1_min_date_per_lp