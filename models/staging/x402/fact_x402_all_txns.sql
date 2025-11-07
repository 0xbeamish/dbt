{{
    config(
        materialized="table",
        snowflake_warehouse="X402"
    )
}}

WITH categories AS (
    SELECT
        LOWER(pay_to_address) AS pay_to_address
        , category
    FROM {{ ref('coinbase_bazaar_categories') }}
)

SELECT
    f.date
    , f.chain
    , f.facilitator_name
    , f.tx_hash
    , f.contract_address
    , f.token_symbol
    , f.to_address
    , COALESCE(c.category, 'Unknown') AS category
    , f.amount_usd
FROM {{ ref('fact_x402_base_txns') }} f
LEFT JOIN categories c ON f.to_address = c.pay_to_address

UNION ALL

SELECT
    f.date
    , f.chain
    , f.facilitator_name
    , f.tx_hash
    , f.contract_address
    , f.token_symbol
    , f.to_address
    , COALESCE(c.category, 'Unknown') AS category
    , f.amount_usd
FROM {{ ref('fact_x402_polygon_txns') }} f
LEFT JOIN categories c ON f.to_address = c.pay_to_address

UNION ALL

SELECT
    f.date
    , f.chain
    , f.facilitator_name
    , f.tx_hash
    , f.contract_address
    , f.token_symbol
    , f.to_address
    , COALESCE(c.category, 'Unknown') AS category
    , f.amount_usd
FROM {{ ref('fact_x402_solana_txns') }} f
LEFT JOIN categories c ON f.to_address = c.pay_to_address
