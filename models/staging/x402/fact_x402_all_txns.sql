{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["tx_hash", "chain"],
        snowflake_warehouse="X402_MD",
        cluster_by=["date", "chain"],
        on_schema_change="append_new_columns"
    )
}}

{#-
    fact_x402_all_txns — unioned, fraud-flagged, category-enriched x402
    transactions across every chain listed below.

    Each per-chain block is an explicit invocation of the
    `x402_chain_block` macro (see macros/x402/x402_chain_block.sql),
    which expands to the same 5-CTE pipeline the prior hand-coded
    version used. Compiled output is byte-equivalent to the previous
    Jinja-loop and pre-loop versions modulo whitespace.

    Adding a new chain:
      1. Create the upstream models the macro expects:
            fact_x402_<chain>_txns          (use macro fact_x402_evm_txns)
            int_x402_funded_pairs_<chain>   (per existing per-chain pattern)
      2. Add one macro call below alongside the others:
            {{ '{{' }} x402_chain_block('<chain>') {{ '}}' }}
      3. Add one `UNION ALL SELECT * FROM <chain>_txns` line in the
         `all_txns` CTE.
      4. `dbt build -s +fact_x402_all_txns`.

    Why explicit calls instead of a Jinja for-loop over a var():
    grep / F12 / search-in-files lands directly on the chain name in
    source. With a pure loop the chain names only appear in compiled
    output under target/, which makes read-time debugging hostile
    (e.g. "where does polygon's fraud_flag come from").

    case_sensitive=true skips LOWER() on address comparisons. Required
    for chains whose address format is case-sensitive: Solana (base58)
    and Ripple/XRPL (base58check r-addresses). All EVM chains use
    case_sensitive=false (the macro default).
-#}

WITH categories AS (
    SELECT
        ARRAY_AGG(DISTINCT server_wallet) WITHIN GROUP (ORDER BY server_wallet) AS server_wallets
        , REPLACE(category, '-', ' ') AS category
        , CASE
            WHEN REGEXP_INSTR(url, '/', 1, 3) > 0
            THEN LEFT(url, REGEXP_INSTR(url, '/', 1, 3) - 1)
            ELSE url
          END AS server_url
        , MAX(url) AS full_server_url
        -- MAX safe: (category, server_url) groups never mix 'manual' and 'llm' (manual rows have NULL url).
        , MAX(category_source) AS category_source
    FROM {{ ref('dim_x402_sellers') }}
    GROUP BY
        REPLACE(category, '-', ' ')
        , CASE
            WHEN REGEXP_INSTR(url, '/', 1, 3) > 0
            THEN LEFT(url, REGEXP_INSTR(url, '/', 1, 3) - 1)
            ELSE url
          END
)
, categories_flattened AS (
    SELECT
        c.category
        , c.category_source
        , c.server_url
        , c.full_server_url
        , c.server_wallets
        , flattened.value::STRING AS server_wallet
    FROM categories c
    , LATERAL FLATTEN(input => c.server_wallets) AS flattened
)
{# Excluded sellers/buyers held in original case so the per-chain join can
   apply the chain-correct casing (LOWER for EVM, identity for Solana).
   Pre-lowering here would silently break Solana's case-sensitive lookups. #}
, excluded_sellers AS (
    SELECT address, chain
    FROM {{ ref('dim_x402_excluded_addresses') }}
    WHERE type = 'seller' AND address IS NOT NULL
)

, excluded_buyers AS (
    SELECT address, chain
    FROM {{ ref('dim_x402_excluded_addresses') }}
    WHERE type = 'buyer' AND address IS NOT NULL
)

-- Per-chain blocks — each line is explicit, grep-able, and F12-jumpable.
-- The 5-CTE expansion (<chain>_txns_deduped → ... → <chain>_txns) lives in
-- the x402_chain_block macro.
{{ x402_chain_block('base') }}
{{ x402_chain_block('polygon') }}
{{ x402_chain_block('solana', case_sensitive=true) }}
{{ x402_chain_block('arbitrum') }}
{{ x402_chain_block('avalanche') }}
{{ x402_chain_block('bsc') }}
{{ x402_chain_block('sei') }}
{{ x402_chain_block('ripple', case_sensitive=true) }}

, all_txns AS (
    SELECT * FROM base_txns
    UNION ALL
    SELECT * FROM polygon_txns
    UNION ALL
    SELECT * FROM solana_txns
    UNION ALL
    SELECT * FROM arbitrum_txns
    UNION ALL
    SELECT * FROM avalanche_txns
    UNION ALL
    SELECT * FROM bsc_txns
    UNION ALL
    SELECT * FROM sei_txns
    UNION ALL
    SELECT * FROM ripple_txns
)

SELECT
    date
    , chain
    , facilitator_name
    , tx_hash
    , token_address
    , token_symbol
    , seller_address
    , category
    , category_source
    , server_url
    , full_server_url
    , amount_usd
    , buyer_address
    , circular_txn_flag
    , funded_by_seller_flag
    , fraud_flag
FROM all_txns
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY tx_hash
    ORDER BY amount_usd DESC, category NULLS LAST, server_url NULLS LAST
) = 1
