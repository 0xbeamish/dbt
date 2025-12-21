{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "token_address", "buyer_address", "seller_address", "amount_usd"],
        incremental_strategy="merge",
        snowflake_warehouse="ANALYTICS_XL"
    )
}}

WITH token_events AS (
    SELECT DISTINCT
        e.transaction_hash AS tx_hash
        , e.block_timestamp
        , e.topics
        , e.event_index
    FROM {{ ref('fact_base_events') }} e
    WHERE e.topic_zero = '0x98de503528ee59b575ef0c0a2576a82497bfc029a5685b209e9ec333479b10a5' -- represents AuthorizationUsed event
        AND DATE(e.block_timestamp) >= '2025-05-01' -- when x402 was launched
        {% if is_incremental() %}
            AND e.block_timestamp > (select dateadd('day', -3, max(date)::timestamp) from {{ this }})
        {% endif %}
)
, events_with_transfers AS (
    SELECT
        te.tx_hash
        , te.block_timestamp
        , LOWER(tt.contract_address) AS token_address
        , LOWER(tt.to_address) AS to_address
        , LOWER(tt.from_address) AS from_address
        , tt.amount_native
        , te.topics
        , te.event_index
    FROM token_events te
    LEFT JOIN {{ ref('fact_base_token_transfers') }} tt
        ON te.tx_hash = tt.transaction_hash
    WHERE tt.contract_address IS NOT NULL 
        AND tt.amount_native IS NOT NULL 
        AND tt.amount_native > 0
)
, facilitators AS (
    SELECT 
        facilitator_name
        , LOWER(facilitator_address) as facilitator_address
    FROM {{ ref('dim_x402_facilitators') }}
    WHERE chain = 'base'
)
, token_prices AS (
    {{ get_coingecko_prices_on_chains(['base']) }}
)
, transactions AS (
    SELECT
        tx_hash
        , LOWER(from_address) AS facilitator_address
    FROM {{ ref('fact_base_transactions_v2') }}
)
, transfers_with_metadata AS (
SELECT
    DATE(ewt.block_timestamp) AS date
    , ewt.tx_hash
        , ewt.block_timestamp
        , ewt.event_index
    , 'base' as chain
    , t.facilitator_address
    , f.facilitator_name
    , ewt.from_address as buyer_address
    , ewt.to_address as seller_address
    , ewt.token_address 
    , COALESCE(token_meta.symbol, p.symbol) AS token_symbol
        , ewt.amount_native
        , COALESCE(p.price, 0) AS price
    , ewt.amount_native * COALESCE(p.price, 0) AS amount_usd
FROM events_with_transfers ewt
LEFT JOIN transactions t
    ON lower(ewt.tx_hash) = lower(t.tx_hash)
INNER JOIN facilitators f 
    ON LOWER(t.facilitator_address) = lower(f.facilitator_address)
LEFT JOIN token_prices p
    ON DATE(ewt.block_timestamp) = p.date
    AND lower(ewt.token_address) = LOWER(p.contract_address)
LEFT JOIN (
    SELECT DISTINCT
        LOWER(address) AS address
        , symbol
    FROM {{ source('BASE_FLIPSIDE', 'dim_contracts') }}
) token_meta
    ON lower(ewt.token_address) = token_meta.address
WHERE LOWER(ewt.to_address) != '0x0000000000000000000000000000000000000000'
)
SELECT
    date
    , tx_hash
    , chain
    , facilitator_address
    , facilitator_name
    , buyer_address
    , seller_address
    , token_address
    , token_symbol
    , amount_usd
FROM transfers_with_metadata
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY tx_hash, token_address, buyer_address, seller_address, amount_usd
    ORDER BY block_timestamp DESC, event_index DESC
) = 1

