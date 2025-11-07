{{
    config(
        materialized="table",
        snowflake_warehouse="X402"
    )
}}

WITH facilitators AS (
    SELECT 
        facilitator_name
        , facilitator_address
    FROM {{ ref('dim_x402_facilitators') }}
    WHERE chain = 'solana'
)
, token_prices AS (
    {{ get_multiple_coingecko_price_with_latest("solana") }}
)
SELECT
    DATE_TRUNC('day', t.block_timestamp) AS date
    , 'solana' as chain
    , f.facilitator_name
    , t.tx_id as tx_hash
    , LOWER(t.mint) AS contract_address
    , token_meta.name AS token_symbol
    , LOWER(t.tx_to) AS to_address
    , t.amount * COALESCE(p.price, 0) AS amount_usd
FROM {{ source("SOLANA_FLIPSIDE", "fact_transfers") }} t
INNER JOIN facilitators f 
    ON LOWER(t.signers[0]::string) = LOWER(f.facilitator_address)
LEFT JOIN token_prices p 
    ON t.block_timestamp::date = p.date 
    AND LOWER(t.mint) = LOWER(p.contract_address)
LEFT JOIN {{ ref('dim_flipside_contracts') }} token_meta
    ON LOWER(t.mint) = LOWER(token_meta.address)
    AND token_meta.chain = 'solana'
WHERE DATE(t.block_timestamp) >= '2025-05-01'
    AND t.mint IS NOT NULL 
    AND t.amount IS NOT NULL 
    AND t.amount > 0

