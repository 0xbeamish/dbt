{{ 
    config(
        materialized="table",
        snowflake_warehouse="MAPLE",
    )
}}

SELECT 
    date,
    buybacks_native
FROM {{ ref('maple_historical_buybacks') }}

UNION ALL

SELECT 
    DATE(block_timestamp) AS date
    , SUM(amount) AS buybacks_native
FROM {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
WHERE 1=1 
    AND LOWER(from_address) = LOWER('0xd6d4Bcde6c816F17889f1Dd3000aF0261B03a196') 
    AND LOWER(to_address) = LOWER('0xc7E8b36E0766D9B04c93De68A9D47dD11f260B45')
    AND DATE(block_timestamp) >= '2025-08-01'
    AND LOWER(contract_address) = LOWER('0x643c4e15d7d62ad0abec4a9bd4b001aa3ef52d66')
GROUP BY 1