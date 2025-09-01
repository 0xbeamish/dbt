{{ 
    config(
        materialized="table",
        snowflake_warehouse="MAPLE",
    )
}}    
    
select
    DATE(block_timestamp) AS date
    , SUM(amount) AS emissions_native
FROM {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
WHERE 1=1 
    AND LOWER(contract_address) = LOWER('0x643c4e15d7d62ad0abec4a9bd4b001aa3ef52d66')
    AND LOWER(from_address) = LOWER('0x0000000000000000000000000000000000000000')
    AND LOWER(tx_hash) != LOWER('0x501a85d22af5d7e41bc3d302396be99b6fc38166be04d485daba1d0314f35a2c')
GROUP BY 1
ORDER BY 1 DESC