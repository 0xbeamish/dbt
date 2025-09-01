{{ 
    config(
        materialized="table",
        snowflake_warehouse="MAPLE",
    )
}}

WITH 
    syrupUSDC_deposits AS (
        SELECT 
            DATE(block_timestamp) AS date,
            origin_from_address,
            SUM(decoded_log:shares_::float / 1e6) AS syrupUSDC_deposits
        FROM {{ source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs') }}
        WHERE 1=1
            AND LOWER(contract_address) = LOWER('0x80ac24aa929eaf5013f6436cda2a7ba190f5cc0b')
            AND LOWER(origin_to_address) = LOWER('0x134ccaaa4f1e4552ec8aecb9e4a2360ddcf8df76')
            AND event_name = 'Deposit'
        GROUP BY 1,2
    )
    , syrupUSDT_deposits AS (
        SELECT 
            DATE(block_timestamp) AS date,
            origin_from_address,
            SUM(decoded_log:shares_::float / 1e6) AS syrupUSDT_deposits
        FROM {{ source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs') }}
        WHERE 1=1
            AND LOWER(contract_address) = LOWER('0x356B8d89c1e1239Cbbb9dE4815c39A1474d5BA7D')
            AND LOWER(origin_to_address) = LOWER('0xf007476bb27430795138c511f18f821e8d1e5ee2')
            AND event_name = 'Deposit'
        GROUP BY 1,2
    )

SELECT 
    COALESCE(usdc.date,usdt.date) AS date,
    COUNT(DISTINCT usdc.origin_from_address) AS syrupUSDC_dau, 
    COUNT(DISTINCT usdt.origin_from_address) AS syrupUSDT_dau, 
    AVG(usdc.syrupUSDC_deposits) AS mean_syrupUSDC_deposited, 
    MEDIAN(usdc.syrupUSDC_deposits) AS median_syrupUSDC_deposited, 
    AVG(usdt.syrupUSDT_deposits) AS mean_syrupUSDT_deposited, 
    MEDIAN(usdt.syrupUSDT_deposits) AS median_syrupUSDT_deposited
FROM syrupUSDC_deposits usdc
FULL OUTER JOIN syrupUSDT_deposits usdt 
    ON usdc.date = usdt.date
GROUP BY COALESCE(usdc.date,usdt.date)
ORDER BY COALESCE(usdc.date,usdt.date) DESC