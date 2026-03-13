{{
    config(
        materialized="incremental",
        unique_key="date",
        snowflake_warehouse="PANCAKESWAP_SM"
    )
}}

SELECT
    DATE(block_timestamp) AS date
    , SUM(IFF(LOWER(from_address) = LOWER('0x0000000000000000000000000000000000000000'), amount, 0)) AS mints
    , SUM(IFF(LOWER(to_address) = LOWER('0x000000000000000000000000000000000000dEaD'), amount, 0)) AS burns
FROM {{source("BSC_FLIPSIDE", "ez_token_transfers")}}
WHERE LOWER(contract_address) = LOWER('0x0E09FaBB73Bd3Ade0a17ECC321fD13a19e81cE82')
    AND (
        LOWER(from_address) = LOWER('0x0000000000000000000000000000000000000000')
        OR LOWER(to_address) = LOWER('0x000000000000000000000000000000000000dEaD')
    )
{% if is_incremental() %}
    AND DATE(block_timestamp) >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
{% endif %}
GROUP BY 1
