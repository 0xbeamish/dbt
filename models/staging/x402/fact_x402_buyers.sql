{{
    config(
        materialized="table",
        snowflake_warehouse="X402"
    )
}}

-- BASE BUYERS
WITH base_txns AS (
    SELECT DISTINCT
        tx_hash
        , date
        , chain
        , facilitator_name
        , category
        , server_url
        , seller_address
        , amount_usd
    FROM {{ ref('fact_x402_all_txns') }}
    WHERE chain = 'base'
)
, base_earliest_events AS (
    SELECT
        b.tx_hash
        , b.date
        , b.facilitator_name
        , b.category
        , b.server_url
        , b.seller_address
        , b.amount_usd
        , e.topics
        , e.event_index
        , ROW_NUMBER() OVER (PARTITION BY e.transaction_hash ORDER BY e.event_index ASC) AS rn
    FROM base_txns b
    INNER JOIN PC_DBT_DB.prod.fact_base_events e
        ON b.tx_hash = e.transaction_hash
)
, base_buyers AS (
    SELECT
        tx_hash
        , date
        , facilitator_name
        , category
        , server_url
        , seller_address
        , amount_usd
        , '0x' || RIGHT(topics[1]::STRING, 40) AS buyer_address
    FROM base_earliest_events
    WHERE rn = 1
        AND topics IS NOT NULL
        AND ARRAY_SIZE(topics) >= 2
)

-- SOLANA BUYERS
, solana_txns AS (
    SELECT DISTINCT
        tx_hash
        , date
        , chain
        , facilitator_name
        , category
        , server_url
        , seller_address
        , amount_usd
    FROM {{ ref('fact_x402_all_txns') }}
    WHERE chain = 'solana'
)
, solana_buyers AS (
    SELECT DISTINCT
        s.tx_hash
        , s.date
        , s.facilitator_name
        , s.category
        , s.server_url
        , s.seller_address
        , s.amount_usd
        , fe.instruction:parsed.info.source::STRING AS buyer_address
    FROM solana_txns s
    INNER JOIN {{ source('SOLANA_FLIPSIDE', 'fact_events') }} fe
        ON s.tx_hash = fe.tx_id
    WHERE fe.event_type = 'transferChecked'
        AND fe.instruction:parsed.info.source IS NOT NULL
)

-- COMBINE ALL
SELECT
    date
    , tx_hash
    , facilitator_name
    , category
    , server_url
    , seller_address
    , amount_usd
    , buyer_address
FROM base_buyers
WHERE buyer_address IS NOT NULL

UNION ALL

SELECT
    date
    , tx_hash
    , facilitator_name
    , category
    , server_url
    , seller_address
    , amount_usd
    , buyer_address
FROM solana_buyers
WHERE buyer_address IS NOT NULL