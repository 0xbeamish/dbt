{{
    config(
        materialized="table",
        snowflake_warehouse="X402"
    )
}}

-- Resolved seller-wallet → category dimension. Drop-in replacement for the
-- direct use of source('PC_DBT_DB_PROD', 'dim_x402_server_categories') in
-- fact_x402_all_txns. Same column contract: (server_wallet, category, url),
-- plus provenance columns (source, source_priority).
--
-- Resolution policy:
--   * If LOWER(server_wallet) appears in dim_x402_manual_seller_labels, that
--     wallet's LLM rows are excluded — the manual row(s) win outright. This
--     preserves the human-override contract: one CSV edit, that wallet is
--     re-classified everywhere downstream.
--   * Otherwise the wallet's LLM rows pass through unchanged. The current
--     fact_x402_all_txns relies on potentially multiple (category, url) rows
--     per wallet (its categories CTE GROUPs by (category, url-truncated)),
--     so we deliberately do NOT dedup at server_wallet level here.
--
-- Filter rules:
--   * NULL or LIKE 'ERROR:%' categories from the LLM source are dropped.
--     The downstream fact join will COALESCE missing matches to 'Other' via
--     its existing line-177 logic, so dropping these rows preserves end-to-
--     end behavior while keeping unparseable strings out of this dimension.
--
-- Solana note: original case of server_wallet is preserved on output (the
-- LLM pipeline does not lowercase). The exclusion lookup uses LOWER on both
-- sides, which is safe in practice — Solana base58 addresses do not have
-- case-variant duplicates of the same key.

WITH manual_wallets AS (
    SELECT DISTINCT LOWER(server_wallet) AS lower_server_wallet
    FROM {{ ref('dim_x402_manual_seller_labels') }}
    -- IS NOT NULL guards are load-bearing: a single NULL leaking into the
    -- exclusion set would make `NOT IN (NULL, ...)` evaluate to NULL for
    -- every LLM row and silently empty the dimension. The seed has a
    -- not_null test, but that's post-hoc — defense in depth here.
    WHERE category IS NOT NULL
        AND server_wallet IS NOT NULL
)

, manual AS (
    SELECT
        server_wallet
        , category
        , CAST(NULL AS STRING) AS url
        , 'manual' AS category_source
        , 0 AS source_priority
    FROM {{ ref('dim_x402_manual_seller_labels') }}
    WHERE category IS NOT NULL
        AND server_wallet IS NOT NULL
)

, llm AS (
    SELECT
        server_wallet
        , category
        , url
        , 'llm' AS category_source
        , 1 AS source_priority
    FROM {{ source('PC_DBT_DB_PROD', 'dim_x402_server_categories') }}
    WHERE category IS NOT NULL
        AND category NOT LIKE 'ERROR:%'
        AND LOWER(server_wallet) NOT IN (SELECT lower_server_wallet FROM manual_wallets)
)

SELECT * FROM manual
UNION ALL
SELECT * FROM llm
