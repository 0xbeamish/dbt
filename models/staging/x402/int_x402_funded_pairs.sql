{{
    config(
        materialized="view",
        snowflake_warehouse="X402_MD"
    )
}}

/*
    Union of per-chain funded pairs tables.

    Each chain is processed separately to avoid CTE memory issues.
    This view combines them for downstream consumers.
*/

SELECT buyer_address, seller_address, chain, date, funding_depth
FROM {{ ref('int_x402_funded_pairs_solana') }}

UNION ALL

SELECT buyer_address, seller_address, chain, date, funding_depth
FROM {{ ref('int_x402_funded_pairs_base') }}

UNION ALL

SELECT buyer_address, seller_address, chain, date, funding_depth
FROM {{ ref('int_x402_funded_pairs_polygon') }}

UNION ALL

SELECT buyer_address, seller_address, chain, date, funding_depth
FROM {{ ref('int_x402_funded_pairs_arbitrum') }}

UNION ALL

SELECT buyer_address, seller_address, chain, date, funding_depth
FROM {{ ref('int_x402_funded_pairs_avalanche') }}

UNION ALL

SELECT buyer_address, seller_address, chain, date, funding_depth
FROM {{ ref('int_x402_funded_pairs_bsc') }}

UNION ALL

SELECT buyer_address, seller_address, chain, date, funding_depth
FROM {{ ref('int_x402_funded_pairs_sei') }}

UNION ALL

SELECT buyer_address, seller_address, chain, date, funding_depth
FROM {{ ref('int_x402_funded_pairs_ripple') }}
