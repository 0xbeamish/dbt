{{
    config(
        materialized="table",
        snowflake_warehouse="X402"
    )
}}

-- Resolved seller-wallet → category dimension. Drop-in replacement for the
-- direct use of source('PC_DBT_DB_PROD', 'dim_x402_server_categories') in
-- fact_x402_all_txns. Same column contract: (server_wallet, category, url),
-- plus provenance columns (category_source, source_priority).
--
-- Three-tier resolution (each higher tier excludes downstream matches by
-- LOWER(server_wallet)):
--   * Tier 0 (manual)  — dim_x402_manual_seller_labels CSV. Curated.
--   * Tier 1 (rules)   — dim_x402_seller_rules. Deterministic regex/ILIKE
--                        matchers against raw_server_labels. Conservative;
--                        only fires on unambiguous signals.
--   * Tier 2 (llm)     — dim_x402_server_categories. LLM-categorized
--                        catch-all written by the Modal pipeline.
--
-- This preserves the human-override contract (manual edit → wallet reclass
-- everywhere downstream) and adds a deterministic rules layer underneath
-- so the LLM only handles ambiguous tail cases.
--
-- Filter rules:
--   * NULL or LIKE 'ERROR:%' categories from the LLM source are dropped.
--     The downstream fact join will COALESCE missing matches to 'Other' via
--     its existing line-177 logic, so dropping these rows preserves end-to-
--     end behavior while keeping unparseable strings out of this dimension.
--
-- Multi-row contract: for non-manual non-rules wallets, LLM rows pass
-- through unchanged so the multi-(category,url)-per-wallet semantics that
-- fact_x402_all_txns relies on (its categories CTE GROUPs by category+url)
-- are preserved. Manual and rules tiers emit one row per wallet.
--
-- Solana note: original case of server_wallet is preserved on output (the
-- LLM pipeline does not lowercase). The exclusion lookups use LOWER on both
-- sides, which is safe in practice — Solana base58 addresses do not have
-- case-variant duplicates of the same key.

WITH manual_wallets AS (
    SELECT DISTINCT LOWER(server_wallet) AS lower_server_wallet
    FROM {{ ref('dim_x402_manual_seller_labels') }}
    -- IS NOT NULL guards are load-bearing: a single NULL leaking into the
    -- exclusion set would make `NOT IN (NULL, ...)` evaluate to NULL for
    -- every downstream row and silently empty the dimension. Seeds have
    -- a not_null test, but that's post-hoc — defense in depth here.
    WHERE category IS NOT NULL
        AND server_wallet IS NOT NULL
)

, rules_wallets AS (
    SELECT DISTINCT LOWER(server_wallet) AS lower_server_wallet
    FROM {{ ref('dim_x402_seller_rules') }}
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

, rules AS (
    SELECT
        server_wallet
        , category
        , url
        , 'rules' AS category_source
        , 1 AS source_priority
    FROM {{ ref('dim_x402_seller_rules') }}
    WHERE category IS NOT NULL
        AND server_wallet IS NOT NULL
        AND LOWER(server_wallet) NOT IN (SELECT lower_server_wallet FROM manual_wallets)
)

, llm AS (
    SELECT
        server_wallet
        , category
        , url
        , 'llm' AS category_source
        , 2 AS source_priority
    FROM {{ source('PC_DBT_DB_PROD', 'dim_x402_server_categories') }}
    WHERE category IS NOT NULL
        AND category NOT LIKE 'ERROR:%'
        AND LOWER(server_wallet) NOT IN (SELECT lower_server_wallet FROM manual_wallets)
        AND LOWER(server_wallet) NOT IN (SELECT lower_server_wallet FROM rules_wallets)
)

SELECT * FROM manual
UNION ALL
SELECT * FROM rules
UNION ALL
SELECT * FROM llm
