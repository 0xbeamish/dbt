{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "token_address", "buyer_address", "seller_address", "amount_usd"],
        incremental_strategy="merge",
        snowflake_warehouse="X402"
    )
}}

WITH facilitators AS (
    SELECT 
        facilitator_name
        , LOWER(facilitator_address) as facilitator_address
    FROM {{ ref('dim_x402_facilitators') }}
    WHERE chain = 'solana'
)
, filtered_transfers AS (
    SELECT
        tt.tx_id AS tx_hash
        , tt.block_timestamp
        , tt.mint AS token_address
        , tt.tx_to AS to_address
        , tt.tx_from AS from_address
        , CASE 
            WHEN tt.signers[0]::STRING = tt.tx_from
            THEN tt.signers[1]::STRING
            ELSE tt.signers[0]::STRING
          END AS facilitator_address
        , tt.amount AS amount_native
    FROM {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }} tt
    WHERE DATE(tt.block_timestamp) >= '2025-10-01' -- when x402 was launched on Solana
        AND tt.mint IS NOT NULL 
        AND tt.amount IS NOT NULL 
        AND tt.amount > 0
        AND ARRAY_SIZE(tt.signers) <= 2
        {% if is_incremental() %}
            AND tt.block_timestamp > (select dateadd('day', -3, max(date)::timestamp) from {{ this }})
        {% endif %}
)
, token_prices AS (
    {{ get_multiple_coingecko_price_with_latest("solana") }}
)

SELECT
    DATE_TRUNC('day', ft.block_timestamp) AS date
    , ft.tx_hash
    , 'solana' as chain
    , ft.facilitator_address
    , f.facilitator_name
    , ft.from_address AS buyer_address
    , ft.to_address AS seller_address
    , ft.token_address
    , COALESCE(token_meta.name, p.symbol) AS token_symbol
    , ft.amount_native * COALESCE(p.price, 0) AS amount_usd
FROM filtered_transfers ft
INNER JOIN facilitators f 
    ON lower(ft.facilitator_address) = f.facilitator_address
LEFT JOIN token_prices p 
    ON ft.block_timestamp::date = p.date 
    AND lower(ft.token_address) = LOWER(p.contract_address)
LEFT JOIN {{ ref('dim_flipside_contracts') }} token_meta
    ON lower(ft.token_address) = LOWER(token_meta.address)
    AND token_meta.chain = 'solana'
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY ft.tx_hash, ft.token_address, ft.from_address, ft.to_address, ft.amount_native * COALESCE(p.price, 0)
    ORDER BY ft.block_timestamp DESC
) = 1

