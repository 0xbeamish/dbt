{{
    config(
        materialized="table",
        snowflake_warehouse="ONDO"
    )
}}

SELECT
    da.date
    , da.token
    , da.contract_address
    , da.balance AS balance_native
    , da.balance * gm.price AS balance
FROM {{ ref("fact_ondo_ethereum_address_balances") }} da
LEFT JOIN {{ ref("fact_ondo_gm_market_data") }} gm ON da.date = DATE(gm.timestamp) AND LOWER(da.token) = LOWER(gm.symbol)
WHERE LOWER(da.address) = LOWER('0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb')
ORDER BY 1 DESC