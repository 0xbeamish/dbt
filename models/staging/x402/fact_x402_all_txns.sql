{{
    config(
        materialized="table",
        snowflake_warehouse="X402"
    )
}}

WITH categories AS (
    SELECT
        server_wallet
        , REPLACE(category, '-', ' ') AS category
        , url AS server_url
    FROM {{ source('PC_DBT_DB_PROD', 'dim_x402_server_categories') }}
)

SELECT
    f.date
    , f.chain
    , f.facilitator_name
    , f.tx_hash
    , f.contract_address
    , f.token_symbol
    , f.to_address
    , COALESCE(c.category, 'Other') AS category
    , c.server_url
    , f.amount_usd
FROM {{ ref('fact_x402_base_txns') }} f
LEFT JOIN categories c ON LOWER(f.to_address) = LOWER(c.server_wallet)
WHERE f.amount_usd > 0

UNION ALL

SELECT
    f.date
    , f.chain
    , f.facilitator_name
    , f.tx_hash
    , f.contract_address
    , f.token_symbol
    , f.to_address
    , COALESCE(c.category, 'Other') AS category
    , c.server_url
    , f.amount_usd
FROM {{ ref('fact_x402_polygon_txns') }} f
LEFT JOIN categories c ON LOWER(f.to_address) = LOWER(c.server_wallet)
WHERE f.amount_usd > 0

UNION ALL

SELECT
    f.date
    , f.chain
    , f.facilitator_name
    , f.tx_hash
    , f.contract_address
    , f.token_symbol
    , f.to_address
    , COALESCE(c.category, 'Other') AS category
    , c.server_url
    , f.amount_usd
FROM {{ ref('fact_x402_solana_txns') }} f
LEFT JOIN categories c ON LOWER(f.to_address) = LOWER(c.server_wallet)
WHERE f.amount_usd > 0
