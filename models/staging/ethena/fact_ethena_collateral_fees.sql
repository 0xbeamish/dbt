{{
    config(
        materialized='table',
        snowflake_warehouse='ETHENA'
    )
}}

SELECT
    DATE(block_timestamp) AS date
    , SUM(decoded_log:usde_amount::float/1e21) AS collateral_fees
FROM {{ source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs') }}
WHERE 1=1
    AND LOWER(contract_address) IN (
                                    LOWER('0x2cc440b721d2cafd6d64908d6d8c4acc57f8afc3') --MintAndRedeemV1
                                    , LOWER('0xe3490297a08d6fC8Da46Edb7B6142E4F461b62D3') --MintAndRedeemV2
                                )
    AND event_name = 'Mint'
GROUP BY 1
ORDER BY 1 DESC
