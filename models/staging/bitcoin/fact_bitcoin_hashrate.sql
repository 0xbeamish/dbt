{{
    config(
        materialized="table",
        snowflake_warehouse="BITCOIN",
    )
}}

WITH block_intervals AS (
    SELECT 
        block_number,
        block_timestamp,
        difficulty,
        LAG(block_timestamp) OVER (ORDER BY block_number) AS prev_timestamp,
        DATEDIFF('second', LAG(block_timestamp) OVER (ORDER BY block_number), block_timestamp) AS actual_block_time
    FROM {{ source("BITCOIN_FLIPSIDE_OSS", "fact_blocks") }}
    WHERE difficulty IS NOT NULL
    ORDER BY 1 DESC
)

, hashrate_calc AS (
    SELECT 
        block_timestamp,
        block_timestamp::date AS date,
        actual_block_time,
        difficulty,
        CASE 
            WHEN DATEDIFF('second', prev_timestamp, block_timestamp) > 0 
            THEN ((difficulty * POW(2, 32)) / DATEDIFF('second', prev_timestamp, block_timestamp)) / 1e12
            ELSE (difficulty * POW(2, 32)) / 600 / 1e12 
        END AS hashrate_th,
        difficulty * POW(2, 32) / 600 / 1e12 AS hashrate_th_hardcode
    FROM block_intervals
    WHERE prev_timestamp IS NOT NULL
    -- AND block_timestamp::date = '2025-11-25'
    ORDER BY 1 DESC
)

, daily_avg AS (
    SELECT 
        date,
        AVG(actual_block_time) avg_time,
        AVG(difficulty) as avg_diff,
        AVG(hashrate_th) AS daily_hashrate_th,
        AVG(hashrate_th_hardcode) as daily_hashrate_th_hardcode
    FROM hashrate_calc
    GROUP BY date
)

SELECT 
    date,
    avg_diff * POW(2, 32) / avg_time / 1e12 as daily_hashrate,
    avg_diff as difficulty,
    avg_time as avg_block_time,
    AVG(daily_hashrate) OVER (
        ORDER BY date 
        ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
    ) AS hashrate_7dma_th,
    AVG(daily_hashrate) OVER (
        ORDER BY date 
        ROWS BETWEEN 29 PRECEDING AND CURRENT ROW
    ) AS hashrate_30dma_th
FROM daily_avg
ORDER BY date