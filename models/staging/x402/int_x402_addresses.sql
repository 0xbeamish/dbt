{{
    config(
        materialized="table",
        snowflake_warehouse="X402_MD",
        alias="int_x402_addresses"
    )
}}

/*
    All unique addresses that have appeared as buyer or seller in x402 transactions.
    Used to filter the relevant_transfers table to only include transfers involving x402 participants.

    Full refresh - this table is small (thousands of addresses) and needs to be complete
    for the relevant_transfers filter to work correctly.
*/

WITH solana_addresses AS (
    SELECT DISTINCT buyer_address AS address, 'solana' AS chain FROM {{ ref('fact_x402_solana_txns') }}
    UNION
    SELECT DISTINCT seller_address AS address, 'solana' AS chain FROM {{ ref('fact_x402_solana_txns') }}
)

, base_addresses AS (
    SELECT DISTINCT LOWER(buyer_address) AS address, 'base' AS chain FROM {{ ref('fact_x402_base_txns') }}
    UNION
    SELECT DISTINCT LOWER(seller_address) AS address, 'base' AS chain FROM {{ ref('fact_x402_base_txns') }}
)

, polygon_addresses AS (
    SELECT DISTINCT LOWER(buyer_address) AS address, 'polygon' AS chain FROM {{ ref('fact_x402_polygon_txns') }}
    UNION
    SELECT DISTINCT LOWER(seller_address) AS address, 'polygon' AS chain FROM {{ ref('fact_x402_polygon_txns') }}
)

, arbitrum_addresses AS (
    SELECT DISTINCT LOWER(buyer_address) AS address, 'arbitrum' AS chain FROM {{ ref('fact_x402_arbitrum_txns') }}
    UNION
    SELECT DISTINCT LOWER(seller_address) AS address, 'arbitrum' AS chain FROM {{ ref('fact_x402_arbitrum_txns') }}
)

, avalanche_addresses AS (
    SELECT DISTINCT LOWER(buyer_address) AS address, 'avalanche' AS chain FROM {{ ref('fact_x402_avalanche_txns') }}
    UNION
    SELECT DISTINCT LOWER(seller_address) AS address, 'avalanche' AS chain FROM {{ ref('fact_x402_avalanche_txns') }}
)

, bsc_addresses AS (
    SELECT DISTINCT LOWER(buyer_address) AS address, 'bsc' AS chain FROM {{ ref('fact_x402_bsc_txns') }}
    UNION
    SELECT DISTINCT LOWER(seller_address) AS address, 'bsc' AS chain FROM {{ ref('fact_x402_bsc_txns') }}
)

, sei_addresses AS (
    SELECT DISTINCT LOWER(buyer_address) AS address, 'sei' AS chain FROM {{ ref('fact_x402_sei_txns') }}
    UNION
    SELECT DISTINCT LOWER(seller_address) AS address, 'sei' AS chain FROM {{ ref('fact_x402_sei_txns') }}
)

SELECT address, chain FROM solana_addresses
UNION ALL
SELECT address, chain FROM base_addresses
UNION ALL
SELECT address, chain FROM polygon_addresses
UNION ALL
SELECT address, chain FROM arbitrum_addresses
UNION ALL
SELECT address, chain FROM avalanche_addresses
UNION ALL
SELECT address, chain FROM bsc_addresses
UNION ALL
SELECT address, chain FROM sei_addresses
