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
, categories_with_lower AS (
    SELECT
        c.category
        , c.server_url
        , MAX(c.full_server_url) AS full_server_url
        , ARRAY_AGG(LOWER(flattened.value::STRING)) WITHIN GROUP (ORDER BY flattened.value::STRING) AS server_wallets_lower
    FROM categories c
    , LATERAL FLATTEN(input => c.server_wallets) AS flattened
    GROUP BY c.category, c.server_url
)

, excluded_sellers AS (
    SELECT LOWER(address) AS address, chain
    FROM {{ ref('dim_x402_excluded_addresses') }}
    WHERE type = 'seller' AND address IS NOT NULL
)

, excluded_buyers AS (
    SELECT LOWER(address) AS address, chain
    FROM {{ ref('dim_x402_excluded_addresses') }}
    WHERE type = 'buyer' AND address IS NOT NULL
)

, base_txns_deduped AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , seller_address AS original_seller_address
        , amount_usd
        , buyer_address
    FROM {{ ref('fact_x402_base_txns') }}
    WHERE amount_usd > 0
        -- Exclude self-dealing: facilitator acting as buyer
        AND LOWER(facilitator_address) != LOWER(buyer_address)
        AND NOT EXISTS (
            SELECT 1 FROM excluded_sellers
            WHERE chain = 'base' AND address = LOWER(seller_address)
        )
        AND NOT EXISTS (
            SELECT 1 FROM excluded_buyers
            WHERE chain = 'base' AND address = LOWER(buyer_address)
        )
        {% if is_incremental() %}
            {% set backfill_chains = var('backfill_chains', []) %}
            {% if 'base' not in backfill_chains %}
                {% if var('backfill_date', none) %}
                    -- Backfill from specified date
                    AND date >= '{{ var("backfill_date") }}'::DATE
                {% else %}
                    -- Reprocess previous 3 days to catch late-arriving data
                    AND date >= DATEADD('day', -3, CURRENT_DATE())
                {% endif %}
            {% endif %}
            {# If chain is in backfill_chains, no date filter = full refresh for this chain #}
        {% endif %}
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY tx_hash
        ORDER BY amount_usd DESC
    ) = 1
)
, base_txns_raw AS (
SELECT
    f.date
    , f.chain
    , f.facilitator_name
    , f.tx_hash
    , f.token_address
    , f.token_symbol
        , f.original_seller_address
    , f.amount_usd
    , f.buyer_address
        , cf.category
        , cf.category_source
        , cf.server_url
        , COALESCE(cf.full_server_url, c.full_server_url) AS full_server_url
        , c.server_wallets
        , c_lower.server_wallets_lower
    FROM base_txns_deduped f
    LEFT JOIN categories_flattened cf
        ON LOWER(f.original_seller_address) = LOWER(cf.server_wallet)
    LEFT JOIN categories c
        ON cf.category = c.category
        AND cf.server_url = c.server_url
    LEFT JOIN categories_with_lower c_lower
        ON c.category = c_lower.category
        AND c.server_url = c_lower.server_url
)
, base_txns_wallets AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , original_seller_address
        , amount_usd
        , buyer_address
        , category
        , category_source
        , server_url
        , full_server_url
        , flattened.value::STRING AS server_wallet
    FROM base_txns_raw
    , LATERAL FLATTEN(input => COALESCE(server_wallets, ARRAY_CONSTRUCT(original_seller_address))) AS flattened
)
, base_txns_aggregated AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , original_seller_address
        , amount_usd
        , buyer_address
        , ARRAY_DISTINCT(ARRAY_AGG(server_wallet) WITHIN GROUP (ORDER BY server_wallet)) AS all_server_wallets
        , ARRAY_DISTINCT(ARRAY_AGG(LOWER(server_wallet)) WITHIN GROUP (ORDER BY LOWER(server_wallet))) AS all_server_wallets_lower
        , MAX(category) AS category
        , MAX(category_source) AS category_source
        , MAX(server_url) AS server_url
        , MAX(full_server_url) AS full_server_url
    FROM base_txns_wallets
    GROUP BY date, chain, facilitator_name, tx_hash, token_address, token_symbol, original_seller_address, amount_usd, buyer_address
)
, base_txns AS (
    SELECT
        t.date
        , t.chain
        , t.facilitator_name
        , t.tx_hash
        , t.token_address
        , t.token_symbol
        , COALESCE(t.all_server_wallets, ARRAY_CONSTRUCT(t.original_seller_address)) AS seller_address
        , COALESCE(CASE WHEN t.category LIKE 'ERROR:%' THEN NULL ELSE t.category END, 'Other') AS category
        -- Mirror the ERROR-strip on category_source so the contract holds: category='Other' via ERROR ↔ category_source=NULL.
        , CASE WHEN t.category LIKE 'ERROR:%' THEN NULL ELSE t.category_source END AS category_source
        , t.server_url
        , t.full_server_url
        , t.amount_usd
        , t.buyer_address
        , CASE
            WHEN ARRAY_CONTAINS(LOWER(t.buyer_address)::VARIANT, COALESCE(t.all_server_wallets_lower, ARRAY_CONSTRUCT(LOWER(t.original_seller_address))))
            THEN 1
            ELSE 0
          END AS circular_txn_flag
        , CASE
            WHEN fp.buyer_address IS NOT NULL THEN 1
            ELSE 0
          END AS funded_by_seller_flag
        , CASE
            WHEN ARRAY_CONTAINS(LOWER(t.buyer_address)::VARIANT, COALESCE(t.all_server_wallets_lower, ARRAY_CONSTRUCT(LOWER(t.original_seller_address))))
               OR fp.buyer_address IS NOT NULL
            THEN 1
            ELSE 0
          END AS fraud_flag
    FROM base_txns_aggregated t
    LEFT JOIN {{ ref('int_x402_funded_pairs') }} fp
        ON LOWER(t.buyer_address) = fp.buyer_address
        AND LOWER(t.original_seller_address) = fp.seller_address
        AND fp.chain = 'base'
        AND t.date = fp.date
)
, polygon_txns_deduped AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , seller_address AS original_seller_address
        , amount_usd
        , buyer_address
    FROM {{ ref('fact_x402_polygon_txns') }}
    WHERE amount_usd > 0
        -- Exclude self-dealing: facilitator acting as buyer
        AND LOWER(facilitator_address) != LOWER(buyer_address)
        AND NOT EXISTS (
            SELECT 1 FROM excluded_sellers
            WHERE chain = 'polygon' AND address = LOWER(seller_address)
        )
        AND NOT EXISTS (
            SELECT 1 FROM excluded_buyers
            WHERE chain = 'polygon' AND address = LOWER(buyer_address)
        )
        {% if is_incremental() %}
            {% set backfill_chains = var('backfill_chains', []) %}
            {% if 'polygon' not in backfill_chains %}
                {% if var('backfill_date', none) %}
                    -- Backfill from specified date
                    AND date >= '{{ var("backfill_date") }}'::DATE
                {% else %}
                    -- Reprocess previous 3 days to catch late-arriving data
                    AND date >= DATEADD('day', -3, CURRENT_DATE())
                {% endif %}
            {% endif %}
            {# If chain is in backfill_chains, no date filter = full refresh for this chain #}
        {% endif %}
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY tx_hash
        ORDER BY amount_usd DESC
    ) = 1
)
, polygon_txns_raw AS (
SELECT
    f.date
    , f.chain
    , f.facilitator_name
    , f.tx_hash
    , f.token_address
    , f.token_symbol
        , f.original_seller_address
    , f.amount_usd
    , f.buyer_address
        , cf.category
        , cf.category_source
        , cf.server_url
        , COALESCE(cf.full_server_url, c.full_server_url) AS full_server_url
        , c.server_wallets
        , c_lower.server_wallets_lower
    FROM polygon_txns_deduped f
    LEFT JOIN categories_flattened cf
        ON LOWER(f.original_seller_address) = lower(cf.server_wallet)
    LEFT JOIN categories c
        ON cf.category = c.category
        AND cf.server_url = c.server_url
    LEFT JOIN categories_with_lower c_lower
        ON c.category = c_lower.category
        AND c.server_url = c_lower.server_url
)
, polygon_txns_wallets AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , original_seller_address
        , amount_usd
        , buyer_address
        , category
        , category_source
        , server_url
        , full_server_url
        , flattened.value::STRING AS server_wallet
    FROM polygon_txns_raw
    , LATERAL FLATTEN(input => COALESCE(server_wallets, ARRAY_CONSTRUCT(original_seller_address))) AS flattened
)
, polygon_txns_aggregated AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , original_seller_address
        , amount_usd
        , buyer_address
        , ARRAY_DISTINCT(ARRAY_AGG(server_wallet) WITHIN GROUP (ORDER BY server_wallet)) AS all_server_wallets
        , ARRAY_DISTINCT(ARRAY_AGG(LOWER(server_wallet)) WITHIN GROUP (ORDER BY LOWER(server_wallet))) AS all_server_wallets_lower
        , MAX(category) AS category
        , MAX(category_source) AS category_source
        , MAX(server_url) AS server_url
        , MAX(full_server_url) AS full_server_url
    FROM polygon_txns_wallets
    GROUP BY date, chain, facilitator_name, tx_hash, token_address, token_symbol, original_seller_address, amount_usd, buyer_address
)
, polygon_txns AS (
    SELECT
        t.date
        , t.chain
        , t.facilitator_name
        , t.tx_hash
        , t.token_address
        , t.token_symbol
        , COALESCE(t.all_server_wallets, ARRAY_CONSTRUCT(t.original_seller_address)) AS seller_address
        , COALESCE(CASE WHEN t.category LIKE 'ERROR:%' THEN NULL ELSE t.category END, 'Other') AS category
        -- Mirror the ERROR-strip on category_source so the contract holds: category='Other' via ERROR ↔ category_source=NULL.
        , CASE WHEN t.category LIKE 'ERROR:%' THEN NULL ELSE t.category_source END AS category_source
        , t.server_url
        , t.full_server_url
        , t.amount_usd
        , t.buyer_address
        , CASE
            WHEN ARRAY_CONTAINS(LOWER(t.buyer_address)::VARIANT, COALESCE(t.all_server_wallets_lower, ARRAY_CONSTRUCT(LOWER(t.original_seller_address))))
            THEN 1
            ELSE 0
          END AS circular_txn_flag
        , CASE
            WHEN fp.buyer_address IS NOT NULL THEN 1
            ELSE 0
          END AS funded_by_seller_flag
        , CASE
            WHEN ARRAY_CONTAINS(LOWER(t.buyer_address)::VARIANT, COALESCE(t.all_server_wallets_lower, ARRAY_CONSTRUCT(LOWER(t.original_seller_address))))
               OR fp.buyer_address IS NOT NULL
            THEN 1
            ELSE 0
          END AS fraud_flag
    FROM polygon_txns_aggregated t
    LEFT JOIN {{ ref('int_x402_funded_pairs') }} fp
        ON LOWER(t.buyer_address) = fp.buyer_address
        AND LOWER(t.original_seller_address) = fp.seller_address
        AND fp.chain = 'polygon'
        AND t.date = fp.date
)
, solana_txns_deduped AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , seller_address AS original_seller_address
        , amount_usd
        , buyer_address
    FROM {{ ref('fact_x402_solana_txns') }}
    WHERE amount_usd > 0
        -- Note: Solana addresses are case-sensitive (base58), no LOWER()
        -- Exclude self-dealing: facilitator acting as buyer
        AND facilitator_address != buyer_address
        AND NOT EXISTS (
            SELECT 1 FROM excluded_sellers
            WHERE chain = 'solana' AND address = seller_address
        )
        AND NOT EXISTS (
            SELECT 1 FROM excluded_buyers
            WHERE chain = 'solana' AND address = buyer_address
        )
        {% if is_incremental() %}
            {% set backfill_chains = var('backfill_chains', []) %}
            {% if 'solana' not in backfill_chains %}
                {% if var('backfill_date', none) %}
                    -- Backfill from specified date
                    AND date >= '{{ var("backfill_date") }}'::DATE
                {% else %}
                    -- Reprocess previous 3 days to catch late-arriving data
                    AND date >= DATEADD('day', -3, CURRENT_DATE())
                {% endif %}
            {% endif %}
            {# If chain is in backfill_chains, no date filter = full refresh for this chain #}
        {% endif %}
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY tx_hash
        ORDER BY amount_usd DESC
    ) = 1
)
, solana_txns_raw AS (
SELECT
    f.date
    , f.chain
    , f.facilitator_name
    , f.tx_hash
    , f.token_address
    , f.token_symbol
        , f.original_seller_address
    , f.amount_usd
    , f.buyer_address
        , cf.category
        , cf.category_source
        , cf.server_url
        , COALESCE(cf.full_server_url, c.full_server_url) AS full_server_url
        , c.server_wallets
        , c_lower.server_wallets_lower
    FROM solana_txns_deduped f
    -- Note: Solana addresses are case-sensitive (base58), no LOWER()
    LEFT JOIN categories_flattened cf
        ON f.original_seller_address = cf.server_wallet
    LEFT JOIN categories c
        ON cf.category = c.category
        AND cf.server_url = c.server_url
    LEFT JOIN categories_with_lower c_lower
        ON c.category = c_lower.category
        AND c.server_url = c_lower.server_url
)
, solana_txns_wallets AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , original_seller_address
        , amount_usd
        , buyer_address
        , category
        , category_source
        , server_url
        , full_server_url
        , flattened.value::STRING AS server_wallet
    FROM solana_txns_raw
    , LATERAL FLATTEN(input => COALESCE(server_wallets, ARRAY_CONSTRUCT(original_seller_address))) AS flattened
)
, solana_txns_aggregated AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , original_seller_address
        , amount_usd
        , buyer_address
        , ARRAY_DISTINCT(ARRAY_AGG(server_wallet) WITHIN GROUP (ORDER BY server_wallet)) AS all_server_wallets
        -- Note: Solana addresses are case-sensitive (base58), no LOWER() - reuse all_server_wallets
        , ARRAY_DISTINCT(ARRAY_AGG(server_wallet) WITHIN GROUP (ORDER BY server_wallet)) AS all_server_wallets_lower
        , MAX(category) AS category
        , MAX(category_source) AS category_source
        , MAX(server_url) AS server_url
        , MAX(full_server_url) AS full_server_url
    FROM solana_txns_wallets
    GROUP BY date, chain, facilitator_name, tx_hash, token_address, token_symbol, original_seller_address, amount_usd, buyer_address
)
, solana_txns AS (
    SELECT
        t.date
        , t.chain
        , t.facilitator_name
        , t.tx_hash
        , t.token_address
        , t.token_symbol
        , COALESCE(t.all_server_wallets, ARRAY_CONSTRUCT(t.original_seller_address)) AS seller_address
        , COALESCE(CASE WHEN t.category LIKE 'ERROR:%' THEN NULL ELSE t.category END, 'Other') AS category
        -- Mirror the ERROR-strip on category_source so the contract holds: category='Other' via ERROR ↔ category_source=NULL.
        , CASE WHEN t.category LIKE 'ERROR:%' THEN NULL ELSE t.category_source END AS category_source
        , t.server_url
        , t.full_server_url
        , t.amount_usd
        , t.buyer_address
        -- Note: Solana addresses are case-sensitive (base58), no LOWER()
        , CASE
            WHEN ARRAY_CONTAINS(t.buyer_address::VARIANT, COALESCE(t.all_server_wallets_lower, ARRAY_CONSTRUCT(t.original_seller_address)))
            THEN 1
            ELSE 0
          END AS circular_txn_flag
        , CASE
            WHEN fp.buyer_address IS NOT NULL THEN 1
            ELSE 0
          END AS funded_by_seller_flag
        , CASE
            WHEN ARRAY_CONTAINS(t.buyer_address::VARIANT, COALESCE(t.all_server_wallets_lower, ARRAY_CONSTRUCT(t.original_seller_address)))
               OR fp.buyer_address IS NOT NULL
            THEN 1
            ELSE 0
          END AS fraud_flag
    FROM solana_txns_aggregated t
    -- Note: Solana addresses are case-sensitive (base58), no LOWER()
    LEFT JOIN {{ ref('int_x402_funded_pairs') }} fp
        ON t.buyer_address = fp.buyer_address
        AND t.original_seller_address = fp.seller_address
        AND fp.chain = 'solana'
        AND t.date = fp.date
)
-- ARBITRUM
, arbitrum_txns_deduped AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , seller_address AS original_seller_address
        , amount_usd
        , buyer_address
    FROM {{ ref('fact_x402_arbitrum_txns') }}
    WHERE amount_usd > 0
        -- Exclude self-dealing: facilitator acting as buyer
        AND LOWER(facilitator_address) != LOWER(buyer_address)
        AND NOT EXISTS (
            SELECT 1 FROM excluded_sellers
            WHERE chain = 'arbitrum' AND address = LOWER(seller_address)
        )
        AND NOT EXISTS (
            SELECT 1 FROM excluded_buyers
            WHERE chain = 'arbitrum' AND address = LOWER(buyer_address)
        )
        {% if is_incremental() %}
            {% set backfill_chains = var('backfill_chains', []) %}
            {% if 'arbitrum' not in backfill_chains %}
                {% if var('backfill_date', none) %}
                    AND date >= '{{ var("backfill_date") }}'::DATE
                {% else %}
                    AND date >= DATEADD('day', -3, CURRENT_DATE())
                {% endif %}
            {% endif %}
        {% endif %}
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY tx_hash
        ORDER BY amount_usd DESC
    ) = 1
)
, arbitrum_txns_raw AS (
    SELECT
        f.date
        , f.chain
        , f.facilitator_name
        , f.tx_hash
        , f.token_address
        , f.token_symbol
        , f.original_seller_address
        , f.amount_usd
        , f.buyer_address
        , cf.category
        , cf.category_source
        , cf.server_url
        , COALESCE(cf.full_server_url, c.full_server_url) AS full_server_url
        , c.server_wallets
        , c_lower.server_wallets_lower
    FROM arbitrum_txns_deduped f
    LEFT JOIN categories_flattened cf
        ON LOWER(f.original_seller_address) = LOWER(cf.server_wallet)
    LEFT JOIN categories c
        ON cf.category = c.category
        AND cf.server_url = c.server_url
    LEFT JOIN categories_with_lower c_lower
        ON c.category = c_lower.category
        AND c.server_url = c_lower.server_url
)
, arbitrum_txns_wallets AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , original_seller_address
        , amount_usd
        , buyer_address
        , category
        , category_source
        , server_url
        , full_server_url
        , flattened.value::STRING AS server_wallet
    FROM arbitrum_txns_raw
    , LATERAL FLATTEN(input => COALESCE(server_wallets, ARRAY_CONSTRUCT(original_seller_address))) AS flattened
)
, arbitrum_txns_aggregated AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , original_seller_address
        , amount_usd
        , buyer_address
        , ARRAY_DISTINCT(ARRAY_AGG(server_wallet) WITHIN GROUP (ORDER BY server_wallet)) AS all_server_wallets
        , ARRAY_DISTINCT(ARRAY_AGG(LOWER(server_wallet)) WITHIN GROUP (ORDER BY LOWER(server_wallet))) AS all_server_wallets_lower
        , MAX(category) AS category
        , MAX(category_source) AS category_source
        , MAX(server_url) AS server_url
        , MAX(full_server_url) AS full_server_url
    FROM arbitrum_txns_wallets
    GROUP BY date, chain, facilitator_name, tx_hash, token_address, token_symbol, original_seller_address, amount_usd, buyer_address
)
, arbitrum_txns AS (
    SELECT
        t.date
        , t.chain
        , t.facilitator_name
        , t.tx_hash
        , t.token_address
        , t.token_symbol
        , COALESCE(t.all_server_wallets, ARRAY_CONSTRUCT(t.original_seller_address)) AS seller_address
        , COALESCE(CASE WHEN t.category LIKE 'ERROR:%' THEN NULL ELSE t.category END, 'Other') AS category
        -- Mirror the ERROR-strip on category_source so the contract holds: category='Other' via ERROR ↔ category_source=NULL.
        , CASE WHEN t.category LIKE 'ERROR:%' THEN NULL ELSE t.category_source END AS category_source
        , t.server_url
        , t.full_server_url
        , t.amount_usd
        , t.buyer_address
        , CASE
            WHEN ARRAY_CONTAINS(LOWER(t.buyer_address)::VARIANT, COALESCE(t.all_server_wallets_lower, ARRAY_CONSTRUCT(LOWER(t.original_seller_address))))
            THEN 1
            ELSE 0
          END AS circular_txn_flag
        , CASE
            WHEN fp.buyer_address IS NOT NULL THEN 1
            ELSE 0
          END AS funded_by_seller_flag
        , CASE
            WHEN ARRAY_CONTAINS(LOWER(t.buyer_address)::VARIANT, COALESCE(t.all_server_wallets_lower, ARRAY_CONSTRUCT(LOWER(t.original_seller_address))))
               OR fp.buyer_address IS NOT NULL
            THEN 1
            ELSE 0
          END AS fraud_flag
    FROM arbitrum_txns_aggregated t
    LEFT JOIN {{ ref('int_x402_funded_pairs') }} fp
        ON LOWER(t.buyer_address) = fp.buyer_address
        AND LOWER(t.original_seller_address) = fp.seller_address
        AND fp.chain = 'arbitrum'
        AND t.date = fp.date
)

-- AVALANCHE
, avalanche_txns_deduped AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , seller_address AS original_seller_address
        , amount_usd
        , buyer_address
    FROM {{ ref('fact_x402_avalanche_txns') }}
    WHERE amount_usd > 0
        -- Exclude self-dealing: facilitator acting as buyer
        AND LOWER(facilitator_address) != LOWER(buyer_address)
        AND NOT EXISTS (
            SELECT 1 FROM excluded_sellers
            WHERE chain = 'avalanche' AND address = LOWER(seller_address)
        )
        AND NOT EXISTS (
            SELECT 1 FROM excluded_buyers
            WHERE chain = 'avalanche' AND address = LOWER(buyer_address)
        )
        {% if is_incremental() %}
            {% set backfill_chains = var('backfill_chains', []) %}
            {% if 'avalanche' not in backfill_chains %}
                {% if var('backfill_date', none) %}
                    AND date >= '{{ var("backfill_date") }}'::DATE
                {% else %}
                    AND date >= DATEADD('day', -3, CURRENT_DATE())
                {% endif %}
            {% endif %}
        {% endif %}
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY tx_hash
        ORDER BY amount_usd DESC
    ) = 1
)
, avalanche_txns_raw AS (
    SELECT
        f.date
        , f.chain
        , f.facilitator_name
        , f.tx_hash
        , f.token_address
        , f.token_symbol
        , f.original_seller_address
        , f.amount_usd
        , f.buyer_address
        , cf.category
        , cf.category_source
        , cf.server_url
        , COALESCE(cf.full_server_url, c.full_server_url) AS full_server_url
        , c.server_wallets
        , c_lower.server_wallets_lower
    FROM avalanche_txns_deduped f
    LEFT JOIN categories_flattened cf
        ON LOWER(f.original_seller_address) = LOWER(cf.server_wallet)
    LEFT JOIN categories c
        ON cf.category = c.category
        AND cf.server_url = c.server_url
    LEFT JOIN categories_with_lower c_lower
        ON c.category = c_lower.category
        AND c.server_url = c_lower.server_url
)
, avalanche_txns_wallets AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , original_seller_address
        , amount_usd
        , buyer_address
        , category
        , category_source
        , server_url
        , full_server_url
        , flattened.value::STRING AS server_wallet
    FROM avalanche_txns_raw
    , LATERAL FLATTEN(input => COALESCE(server_wallets, ARRAY_CONSTRUCT(original_seller_address))) AS flattened
)
, avalanche_txns_aggregated AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , original_seller_address
        , amount_usd
        , buyer_address
        , ARRAY_DISTINCT(ARRAY_AGG(server_wallet) WITHIN GROUP (ORDER BY server_wallet)) AS all_server_wallets
        , ARRAY_DISTINCT(ARRAY_AGG(LOWER(server_wallet)) WITHIN GROUP (ORDER BY LOWER(server_wallet))) AS all_server_wallets_lower
        , MAX(category) AS category
        , MAX(category_source) AS category_source
        , MAX(server_url) AS server_url
        , MAX(full_server_url) AS full_server_url
    FROM avalanche_txns_wallets
    GROUP BY date, chain, facilitator_name, tx_hash, token_address, token_symbol, original_seller_address, amount_usd, buyer_address
)
, avalanche_txns AS (
    SELECT
        t.date
        , t.chain
        , t.facilitator_name
        , t.tx_hash
        , t.token_address
        , t.token_symbol
        , COALESCE(t.all_server_wallets, ARRAY_CONSTRUCT(t.original_seller_address)) AS seller_address
        , COALESCE(CASE WHEN t.category LIKE 'ERROR:%' THEN NULL ELSE t.category END, 'Other') AS category
        -- Mirror the ERROR-strip on category_source so the contract holds: category='Other' via ERROR ↔ category_source=NULL.
        , CASE WHEN t.category LIKE 'ERROR:%' THEN NULL ELSE t.category_source END AS category_source
        , t.server_url
        , t.full_server_url
        , t.amount_usd
        , t.buyer_address
        , CASE
            WHEN ARRAY_CONTAINS(LOWER(t.buyer_address)::VARIANT, COALESCE(t.all_server_wallets_lower, ARRAY_CONSTRUCT(LOWER(t.original_seller_address))))
            THEN 1
            ELSE 0
          END AS circular_txn_flag
        , CASE
            WHEN fp.buyer_address IS NOT NULL THEN 1
            ELSE 0
          END AS funded_by_seller_flag
        , CASE
            WHEN ARRAY_CONTAINS(LOWER(t.buyer_address)::VARIANT, COALESCE(t.all_server_wallets_lower, ARRAY_CONSTRUCT(LOWER(t.original_seller_address))))
               OR fp.buyer_address IS NOT NULL
            THEN 1
            ELSE 0
          END AS fraud_flag
    FROM avalanche_txns_aggregated t
    LEFT JOIN {{ ref('int_x402_funded_pairs') }} fp
        ON LOWER(t.buyer_address) = fp.buyer_address
        AND LOWER(t.original_seller_address) = fp.seller_address
        AND fp.chain = 'avalanche'
        AND t.date = fp.date
)

-- BSC
, bsc_txns_deduped AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , seller_address AS original_seller_address
        , amount_usd
        , buyer_address
    FROM {{ ref('fact_x402_bsc_txns') }}
    WHERE amount_usd > 0
        -- Exclude self-dealing: facilitator acting as buyer
        AND LOWER(facilitator_address) != LOWER(buyer_address)
        AND NOT EXISTS (
            SELECT 1 FROM excluded_sellers
            WHERE chain = 'bsc' AND address = LOWER(seller_address)
        )
        AND NOT EXISTS (
            SELECT 1 FROM excluded_buyers
            WHERE chain = 'bsc' AND address = LOWER(buyer_address)
        )
        {% if is_incremental() %}
            {% set backfill_chains = var('backfill_chains', []) %}
            {% if 'bsc' not in backfill_chains %}
                {% if var('backfill_date', none) %}
                    AND date >= '{{ var("backfill_date") }}'::DATE
                {% else %}
                    AND date >= DATEADD('day', -3, CURRENT_DATE())
                {% endif %}
            {% endif %}
        {% endif %}
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY tx_hash
        ORDER BY amount_usd DESC
    ) = 1
)
, bsc_txns_raw AS (
    SELECT
        f.date
        , f.chain
        , f.facilitator_name
        , f.tx_hash
        , f.token_address
        , f.token_symbol
        , f.original_seller_address
        , f.amount_usd
        , f.buyer_address
        , cf.category
        , cf.category_source
        , cf.server_url
        , COALESCE(cf.full_server_url, c.full_server_url) AS full_server_url
        , c.server_wallets
        , c_lower.server_wallets_lower
    FROM bsc_txns_deduped f
    LEFT JOIN categories_flattened cf
        ON LOWER(f.original_seller_address) = LOWER(cf.server_wallet)
    LEFT JOIN categories c
        ON cf.category = c.category
        AND cf.server_url = c.server_url
    LEFT JOIN categories_with_lower c_lower
        ON c.category = c_lower.category
        AND c.server_url = c_lower.server_url
)
, bsc_txns_wallets AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , original_seller_address
        , amount_usd
        , buyer_address
        , category
        , category_source
        , server_url
        , full_server_url
        , flattened.value::STRING AS server_wallet
    FROM bsc_txns_raw
    , LATERAL FLATTEN(input => COALESCE(server_wallets, ARRAY_CONSTRUCT(original_seller_address))) AS flattened
)
, bsc_txns_aggregated AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , original_seller_address
        , amount_usd
        , buyer_address
        , ARRAY_DISTINCT(ARRAY_AGG(server_wallet) WITHIN GROUP (ORDER BY server_wallet)) AS all_server_wallets
        , ARRAY_DISTINCT(ARRAY_AGG(LOWER(server_wallet)) WITHIN GROUP (ORDER BY LOWER(server_wallet))) AS all_server_wallets_lower
        , MAX(category) AS category
        , MAX(category_source) AS category_source
        , MAX(server_url) AS server_url
        , MAX(full_server_url) AS full_server_url
    FROM bsc_txns_wallets
    GROUP BY date, chain, facilitator_name, tx_hash, token_address, token_symbol, original_seller_address, amount_usd, buyer_address
)
, bsc_txns AS (
    SELECT
        t.date
        , t.chain
        , t.facilitator_name
        , t.tx_hash
        , t.token_address
        , t.token_symbol
        , COALESCE(t.all_server_wallets, ARRAY_CONSTRUCT(t.original_seller_address)) AS seller_address
        , COALESCE(CASE WHEN t.category LIKE 'ERROR:%' THEN NULL ELSE t.category END, 'Other') AS category
        -- Mirror the ERROR-strip on category_source so the contract holds: category='Other' via ERROR ↔ category_source=NULL.
        , CASE WHEN t.category LIKE 'ERROR:%' THEN NULL ELSE t.category_source END AS category_source
        , t.server_url
        , t.full_server_url
        , t.amount_usd
        , t.buyer_address
        , CASE
            WHEN ARRAY_CONTAINS(LOWER(t.buyer_address)::VARIANT, COALESCE(t.all_server_wallets_lower, ARRAY_CONSTRUCT(LOWER(t.original_seller_address))))
            THEN 1
            ELSE 0
          END AS circular_txn_flag
        , CASE
            WHEN fp.buyer_address IS NOT NULL THEN 1
            ELSE 0
          END AS funded_by_seller_flag
        , CASE
            WHEN ARRAY_CONTAINS(LOWER(t.buyer_address)::VARIANT, COALESCE(t.all_server_wallets_lower, ARRAY_CONSTRUCT(LOWER(t.original_seller_address))))
               OR fp.buyer_address IS NOT NULL
            THEN 1
            ELSE 0
          END AS fraud_flag
    FROM bsc_txns_aggregated t
    LEFT JOIN {{ ref('int_x402_funded_pairs') }} fp
        ON LOWER(t.buyer_address) = fp.buyer_address
        AND LOWER(t.original_seller_address) = fp.seller_address
        AND fp.chain = 'bsc'
        AND t.date = fp.date
)

-- SEI
, sei_txns_deduped AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , seller_address AS original_seller_address
        , amount_usd
        , buyer_address
    FROM {{ ref('fact_x402_sei_txns') }}
    WHERE amount_usd > 0
        -- Exclude self-dealing: facilitator acting as buyer
        AND LOWER(facilitator_address) != LOWER(buyer_address)
        AND NOT EXISTS (
            SELECT 1 FROM excluded_sellers
            WHERE chain = 'sei' AND address = LOWER(seller_address)
        )
        AND NOT EXISTS (
            SELECT 1 FROM excluded_buyers
            WHERE chain = 'sei' AND address = LOWER(buyer_address)
        )
        {% if is_incremental() %}
            {% set backfill_chains = var('backfill_chains', []) %}
            {% if 'sei' not in backfill_chains %}
                {% if var('backfill_date', none) %}
                    AND date >= '{{ var("backfill_date") }}'::DATE
                {% else %}
                    AND date >= DATEADD('day', -3, CURRENT_DATE())
                {% endif %}
            {% endif %}
        {% endif %}
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY tx_hash
        ORDER BY amount_usd DESC
    ) = 1
)
, sei_txns_raw AS (
    SELECT
        f.date
        , f.chain
        , f.facilitator_name
        , f.tx_hash
        , f.token_address
        , f.token_symbol
        , f.original_seller_address
        , f.amount_usd
        , f.buyer_address
        , cf.category
        , cf.category_source
        , cf.server_url
        , COALESCE(cf.full_server_url, c.full_server_url) AS full_server_url
        , c.server_wallets
        , c_lower.server_wallets_lower
    FROM sei_txns_deduped f
    LEFT JOIN categories_flattened cf
        ON LOWER(f.original_seller_address) = LOWER(cf.server_wallet)
    LEFT JOIN categories c
        ON cf.category = c.category
        AND cf.server_url = c.server_url
    LEFT JOIN categories_with_lower c_lower
        ON c.category = c_lower.category
        AND c.server_url = c_lower.server_url
)
, sei_txns_wallets AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , original_seller_address
        , amount_usd
        , buyer_address
        , category
        , category_source
        , server_url
        , full_server_url
        , flattened.value::STRING AS server_wallet
    FROM sei_txns_raw
    , LATERAL FLATTEN(input => COALESCE(server_wallets, ARRAY_CONSTRUCT(original_seller_address))) AS flattened
)
, sei_txns_aggregated AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , original_seller_address
        , amount_usd
        , buyer_address
        , ARRAY_DISTINCT(ARRAY_AGG(server_wallet) WITHIN GROUP (ORDER BY server_wallet)) AS all_server_wallets
        , ARRAY_DISTINCT(ARRAY_AGG(LOWER(server_wallet)) WITHIN GROUP (ORDER BY LOWER(server_wallet))) AS all_server_wallets_lower
        , MAX(category) AS category
        , MAX(category_source) AS category_source
        , MAX(server_url) AS server_url
        , MAX(full_server_url) AS full_server_url
    FROM sei_txns_wallets
    GROUP BY date, chain, facilitator_name, tx_hash, token_address, token_symbol, original_seller_address, amount_usd, buyer_address
)
, sei_txns AS (
    SELECT
        t.date
        , t.chain
        , t.facilitator_name
        , t.tx_hash
        , t.token_address
        , t.token_symbol
        , COALESCE(t.all_server_wallets, ARRAY_CONSTRUCT(t.original_seller_address)) AS seller_address
        , COALESCE(CASE WHEN t.category LIKE 'ERROR:%' THEN NULL ELSE t.category END, 'Other') AS category
        -- Mirror the ERROR-strip on category_source so the contract holds: category='Other' via ERROR ↔ category_source=NULL.
        , CASE WHEN t.category LIKE 'ERROR:%' THEN NULL ELSE t.category_source END AS category_source
        , t.server_url
        , t.full_server_url
        , t.amount_usd
        , t.buyer_address
        , CASE
            WHEN ARRAY_CONTAINS(LOWER(t.buyer_address)::VARIANT, COALESCE(t.all_server_wallets_lower, ARRAY_CONSTRUCT(LOWER(t.original_seller_address))))
            THEN 1
            ELSE 0
          END AS circular_txn_flag
        , CASE
            WHEN fp.buyer_address IS NOT NULL THEN 1
            ELSE 0
          END AS funded_by_seller_flag
        , CASE
            WHEN ARRAY_CONTAINS(LOWER(t.buyer_address)::VARIANT, COALESCE(t.all_server_wallets_lower, ARRAY_CONSTRUCT(LOWER(t.original_seller_address))))
               OR fp.buyer_address IS NOT NULL
            THEN 1
            ELSE 0
          END AS fraud_flag
    FROM sei_txns_aggregated t
    LEFT JOIN {{ ref('int_x402_funded_pairs') }} fp
        ON LOWER(t.buyer_address) = fp.buyer_address
        AND LOWER(t.original_seller_address) = fp.seller_address
        AND fp.chain = 'sei'
        AND t.date = fp.date
)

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