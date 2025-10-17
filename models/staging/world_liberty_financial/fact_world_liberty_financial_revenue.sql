{{
    config(
        materialized="table",
        snowflake_warehouse="WORLD_LIBERTY_FINANCIAL",
    )
}}

SELECT
    DATE(block_timestamp) AS date
    , SUM(amount_usd) AS revenue
    , SUM(amount) AS revenue_native
FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
WHERE 1=1
    AND LOWER(contract_address) = LOWER('0xdA5e1988097297dCdc1f90D4dFE7909e847CBeF6') 
    AND LOWER(to_address) = '0x0000000000000000000000000000000000000000'
    AND LOWER(from_address) = LOWER('0x5be9a4959308a0d0c7bc0870e319314d8d957dbb')
    AND DATE(block_timestamp) > '2025-09-19' --This is when the buybacks governance proposal passed https://vote.worldlibertyfinancial.com/#/proposal/0x21cb61f1d9256335e656d2a63d8ac0ceddb1313ad490c95b713bbef9e313fda2
GROUP BY 1