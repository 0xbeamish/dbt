{{
    config(
        materialized="view",
        snowflake_warehouse="X402"
    )
}}

-- Stub. Fraud detection (depth-1, depth-2 funding pair detection) on XRPL
-- requires the equivalent of EVM's buyer-inflow/seller-outflow models for
-- Payment transactions. That's a separate effort.
--
-- Until then, returns 0 rows so the union in int_x402_funded_pairs is
-- structurally complete. Ripple transactions in fact_x402_all_txns will
-- have funded_by_seller_flag=0 (correct: no signal yet).

SELECT
    CAST(NULL AS DATE) AS date
    , CAST(NULL AS STRING) AS chain
    , CAST(NULL AS STRING) AS buyer_address
    , CAST(NULL AS STRING) AS seller_address
    , CAST(NULL AS INT) AS funding_depth
WHERE FALSE
