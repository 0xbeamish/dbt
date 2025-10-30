{{ 
    config(
        materialized="table",
        snowflake_warehouse="MAPLE",
    )
}}

WITH 
    net_change_in_staked_syrup AS (
        SELECT
            DATE(block_timestamp) AS date
            , SUM(
                CASE
                    WHEN LOWER(from_address) = '0x0000000000000000000000000000000000000000' THEN amount
                    WHEN LOWER(to_address) = '0x0000000000000000000000000000000000000000' THEN -amount
                    ELSE 0
                END) AS net_change
        FROM {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
        WHERE LOWER(contract_address) = LOWER('0xc7E8b36E0766D9B04c93De68A9D47dD11f260B45')
        GROUP BY 1
    )

SELECT 
    date
    , SUM(net_change) OVER (ORDER BY date ASC) AS total_staked_native
FROM net_change_in_staked_syrup
ORDER BY 1 DESC