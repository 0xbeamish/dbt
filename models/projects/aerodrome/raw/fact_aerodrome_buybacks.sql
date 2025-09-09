{{
    config(
        materialized='table',
        snowflake_warehouse='AERODROME',
        database='aerodrome',
        schema='raw',
        alias='fact_aerodrome_buybacks'
    )
}}

WITH public_goods AS (
    WITH pg_usdc AS (
        SELECT tx_hash
        FROM {{ source('BASE_FLIPSIDE', 'ez_token_transfers') }}
        WHERE contract_address =  LOWER('0x833589fcd6edb6e08f4c7c32d4f71b54bda02913')
            AND from_address IN (LOWER('0x833589fcd6edb6e08f4c7c32d4f71b54bda02913'), LOWER('0x10b42e926c2b8ff0200f35ec466d50576c1efa30'))
    )

    SELECT 
        DATE_TRUNC(DAY, block_timestamp)
        , SUM(amount) AS buybacks_native
    FROM {{ source('BASE_FLIPSIDE', 'ez_token_transfers') }}
    WHERE tx_hash IN (SELECT tx_hash FROM pg_usdc)
        AND contract_address = LOWER('0x940181a94a35a4569e4529a3cdfb74e38fd98631') -- AERO
        AND to_address IN (LOWER('0x833589fcd6edb6e08f4c7c32d4f71b54bda02913'), LOWER('0x10b42e926c2b8ff0200f35ec466d50576c1efa30'))
    GROUP BY 1
)

, flight_school AS (
    SELECT
        DATE_TRUNC(DAY, block_timestamp) AS date 
        , SUM(decoded_log:"amountOut"::BIGINT / 1e18) AS buybacks_native
    FROM {{ source('BASE_FLIPSIDE', 'ez_decoded_event_logs')}}
    WHERE topic_0 = '0x66c6d3d5fb004695807675326394a5fccaaed740b55b4e962e2fbf9ef2dc5b44'
        AND contract_address = '0x03c70563e94de5de56c11a0cc4ce3482f592854f'
    GROUP BY 1
)

, maxi_relay_autocompounder AS (
    SELECT
        DATE_TRUNC(DAY, block_timestamp) AS date 
        , SUM(decoded_log:"amountOut"::BIGINT / 1e18) AS buybacks_native
    FROM {{ source('BASE_FLIPSIDE', 'ez_decoded_event_logs')}}
    WHERE topic_0 = '0x5231e9caf9fa6856b27890f39a8e29bb8c0e984a5426200cf0e7ce3bcd2136d5'
        AND contract_address = LOWER('0xc9814f18a8751214f719de15c54d01b3d78ef14f')
    GROUP BY 1
)

, unioned AS (
    SELECT * FROM flight_school
    UNION ALL 
    SELECT * FROM maxi_relay_autocompounder
    UNION ALL
    SELECT * FROM public_goods
)

, prices AS (
    {{get_coingecko_metrics('aerodrome-finance')}}
 )

SELECT 
    u.date
    , SUM(u.buybacks_native) AS buybacks_native
    , SUM(u.buybacks_native * p.price) AS buybacks
FROM unioned u 
LEFT JOIN prices p 
    ON u.date = p.date
GROUP BY 1
ORDER BY 1 DESC
