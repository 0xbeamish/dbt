{{
    config(
        materialized='table',
        snowflake_warehouse="GNOSIS",
    )
 }}
SELECT
    DATE_TRUNC('HOUR', timestamp) AS hour,
    IFF(symbol = 'xDAI', NULL, contract_address_hex) AS token_address,
    IFF(symbol = 'xDAI', 'XDAI', symbol) AS symbol,
    blockchain,
    price,
    decimals,
    volume,
    IFF(symbol = 'xDAI', TRUE, FALSE) AS is_native
FROM {{ source('DUNE_PRICES', 'hour') }}
WHERE
    blockchain = 'gnosis'
