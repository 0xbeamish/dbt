{{
    config(
        materialized="table",
        snowflake_warehouse="X402"
    )
}}

WITH facilitators AS (
    SELECT 
        facilitator_name
        , LOWER(facilitator_address) as facilitator_address
    FROM {{ ref('dim_x402_facilitators') }}
    WHERE chain = 'polygon'
)
, labeled_tx AS (
    SELECT
        tx.tx_hash
        , tx.block_timestamp
        , f.facilitator_name
    FROM {{ source("POLYGON_FLIPSIDE", "fact_transactions") }} tx
    JOIN facilitators f ON LOWER(tx.from_address) = f.facilitator_address
    WHERE tx.tx_succeeded = TRUE
        AND DATE(tx.block_timestamp) >= '2025-05-01'
)
, token_prices AS (
    {{ get_coingecko_prices_on_chains(['polygon']) }}
)
SELECT
    DATE(l.block_timestamp) AS date
    , 'polygon' as chain
    , l.facilitator_name
    , l.tx_hash
    , LOWER(tt.contract_address) AS contract_address
    , COALESCE(token_meta.symbol, p.symbol) AS token_symbol
    , LOWER(tt.to_address) AS to_address
    , tt.amount_precise * COALESCE(p.price, 0) AS amount_usd
FROM labeled_tx l
INNER JOIN {{ source('POLYGON_FLIPSIDE', 'ez_token_transfers') }} tt
    ON l.tx_hash = tt.tx_hash
    AND tt.contract_address IS NOT NULL 
    AND tt.raw_amount IS NOT NULL 
    AND tt.raw_amount > 0
LEFT JOIN token_prices p
    ON l.block_timestamp::date = p.date
    AND LOWER(tt.contract_address) = LOWER(p.contract_address)
LEFT JOIN {{ source('POLYGON_FLIPSIDE', 'dim_contracts') }} token_meta
    ON LOWER(tt.contract_address) = LOWER(token_meta.address)

