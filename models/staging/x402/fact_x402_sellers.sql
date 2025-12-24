{{
    config(
        materialized="incremental",
        unique_key=["seller_address", "receiver_address"],
        incremental_strategy="merge",
        snowflake_warehouse="X402",
        cluster_by=["seller_address", "receiver_address"],
        on_schema_change="append_new_columns"
    )
}}

-- OPTIMIZATION: Pre-compute normalized excluded addresses to avoid repeated LOWER() calls
WITH excluded_addresses AS (
    SELECT LOWER(addr) AS addr_lower
    FROM VALUES
        ('0xfd78ee919681417d192449715b2594ab58f5d002'),
        ('0xe9acf99d58ce1ef9655f953cdcd186e2d1b184a4'),
        ('0xe45b133ddc64be80252b0e9c75a8e74ef280eed6')
    AS t(addr)
)
{% if is_incremental() %}
, existing_seller_receivers AS (
    SELECT 
        LOWER(seller_address) AS seller_address_lower,
        LOWER(receiver_address) AS receiver_address_lower,
        seller_address,
        receiver_address,
        initial_transfer_time
    FROM {{ this }}
)
, existing_sellers AS (
    SELECT DISTINCT LOWER(seller_address) AS seller_address_lower
    FROM existing_seller_receivers
)
, cutoff_date AS (
    SELECT dateadd('day', -7, current_timestamp()) AS cutoff_timestamp
)
{% endif %}
-- BASE SELLERS
-- OPTIMIZATION: Pre-compute normalized seller addresses
, base_distinct_sellers AS (
    SELECT DISTINCT
        t.seller_address,
        LOWER(t.seller_address) AS seller_address_lower
    FROM {{ ref('fact_x402_base_txns') }} t
    WHERE t.seller_address IS NOT NULL
        AND LOWER(t.buyer_address) NOT IN (SELECT addr_lower FROM excluded_addresses)
    {% if is_incremental() %}
        AND DATE(t.date) >= (SELECT DATEADD('day', -7, MAX(DATE(initial_transfer_time))) FROM {{ this }})
    {% endif %}
)
{% if is_incremental() %}
, base_new_sellers AS (
    SELECT ds.seller_address, ds.seller_address_lower
    FROM base_distinct_sellers ds
    LEFT JOIN existing_sellers es
        ON ds.seller_address_lower = es.seller_address_lower
    WHERE es.seller_address_lower IS NULL
)
, base_existing_sellers AS (
    SELECT ds.seller_address, ds.seller_address_lower
    FROM base_distinct_sellers ds
    INNER JOIN existing_sellers es
        ON ds.seller_address_lower = es.seller_address_lower
)
{% endif %}
-- OPTIMIZATION: Pre-compute normalized transfer addresses to avoid repeated LOWER() calls
, base_new_seller_receivers AS (
    SELECT
        ds.seller_address
        , tt.to_address AS receiver_address
        , MIN(tt.block_timestamp) AS initial_transfer_time
        , MIN_BY(tt.tx_hash, tt.block_timestamp) AS tx_hash
    FROM {% if is_incremental() %}base_new_sellers{% else %}base_distinct_sellers{% endif %} ds
    INNER JOIN {{ source('BASE_FLIPSIDE', 'ez_token_transfers') }} tt
        ON ds.seller_address_lower = LOWER(tt.from_address)
    WHERE tt.contract_address IS NOT NULL 
        AND tt.raw_amount IS NOT NULL 
        AND tt.raw_amount > 0
    GROUP BY ds.seller_address, tt.to_address
)
{% if is_incremental() %}
, base_existing_seller_receivers AS (
    SELECT
        ds.seller_address
        , tt.to_address AS receiver_address
        , MIN(tt.block_timestamp) AS initial_transfer_time
        , MIN_BY(tt.tx_hash, tt.block_timestamp) AS tx_hash
    FROM base_existing_sellers ds
    CROSS JOIN cutoff_date cd
    INNER JOIN {{ source('BASE_FLIPSIDE', 'ez_token_transfers') }} tt
        ON ds.seller_address_lower = LOWER(tt.from_address)
        AND tt.block_timestamp >= cd.cutoff_timestamp
    LEFT JOIN existing_seller_receivers esr
        ON ds.seller_address_lower = esr.seller_address_lower
        AND LOWER(tt.to_address) = esr.receiver_address_lower
    WHERE tt.contract_address IS NOT NULL 
        AND tt.raw_amount IS NOT NULL 
        AND tt.raw_amount > 0
        AND esr.seller_address IS NULL  -- Exclude pairs that already exist
    GROUP BY ds.seller_address, tt.to_address
)
, base_seller_receivers AS (
    SELECT * FROM base_new_seller_receivers
    UNION ALL
    SELECT * FROM base_existing_seller_receivers
)
{% else %}
, base_seller_receivers AS (
    SELECT * FROM base_new_seller_receivers
)
{% endif %}

-- POLYGON SELLERS
, polygon_distinct_sellers AS (
    SELECT DISTINCT
        t.seller_address,
        LOWER(t.seller_address) AS seller_address_lower
    FROM {{ ref('fact_x402_polygon_txns') }} t
    WHERE t.seller_address IS NOT NULL
        AND LOWER(t.buyer_address) NOT IN (SELECT addr_lower FROM excluded_addresses)
    {% if is_incremental() %}
        AND DATE(t.date) >= (SELECT DATEADD('day', -7, MAX(DATE(initial_transfer_time))) FROM {{ this }})
    {% endif %}
)
{% if is_incremental() %}
, polygon_new_sellers AS (
    SELECT ds.seller_address, ds.seller_address_lower
    FROM polygon_distinct_sellers ds
    LEFT JOIN existing_sellers es
        ON ds.seller_address_lower = es.seller_address_lower
    WHERE es.seller_address_lower IS NULL
)
, polygon_existing_sellers AS (
    SELECT ds.seller_address, ds.seller_address_lower
    FROM polygon_distinct_sellers ds
    INNER JOIN existing_sellers es
        ON ds.seller_address_lower = es.seller_address_lower
)
{% endif %}
, polygon_new_seller_receivers AS (
    SELECT
        ds.seller_address
        , tt.to_address AS receiver_address
        , MIN(tt.block_timestamp) AS initial_transfer_time
        , MIN_BY(tt.tx_hash, tt.block_timestamp) AS tx_hash
    FROM {% if is_incremental() %}polygon_new_sellers{% else %}polygon_distinct_sellers{% endif %} ds
    INNER JOIN {{ source('POLYGON_FLIPSIDE', 'ez_token_transfers') }} tt
        ON ds.seller_address_lower = LOWER(tt.from_address)
    WHERE tt.contract_address IS NOT NULL 
        AND tt.raw_amount IS NOT NULL 
        AND tt.raw_amount > 0
    GROUP BY ds.seller_address, tt.to_address
)
{% if is_incremental() %}
, polygon_existing_seller_receivers AS (
    SELECT
        ds.seller_address
        , tt.to_address AS receiver_address
        , MIN(tt.block_timestamp) AS initial_transfer_time
        , MIN_BY(tt.tx_hash, tt.block_timestamp) AS tx_hash
    FROM polygon_existing_sellers ds
    CROSS JOIN cutoff_date cd
    INNER JOIN {{ source('POLYGON_FLIPSIDE', 'ez_token_transfers') }} tt
        ON ds.seller_address_lower = LOWER(tt.from_address)
        AND tt.block_timestamp >= cd.cutoff_timestamp
    LEFT JOIN existing_seller_receivers esr
        ON ds.seller_address_lower = esr.seller_address_lower
        AND LOWER(tt.to_address) = esr.receiver_address_lower
    WHERE tt.contract_address IS NOT NULL 
        AND tt.raw_amount IS NOT NULL 
        AND tt.raw_amount > 0
        AND esr.seller_address IS NULL  -- Exclude pairs that already exist
    GROUP BY ds.seller_address, tt.to_address
)
, polygon_seller_receivers AS (
    SELECT * FROM polygon_new_seller_receivers
    UNION ALL
    SELECT * FROM polygon_existing_seller_receivers
)
{% else %}
, polygon_seller_receivers AS (
    SELECT * FROM polygon_new_seller_receivers
)
{% endif %}

-- SOLANA SELLERS
, solana_distinct_sellers AS (
    SELECT DISTINCT
        t.seller_address,
        LOWER(t.seller_address) AS seller_address_lower
    FROM {{ ref('fact_x402_solana_txns') }} t
    WHERE t.seller_address IS NOT NULL
        AND LOWER(t.buyer_address) NOT IN (SELECT addr_lower FROM excluded_addresses)
    {% if is_incremental() %}
        AND DATE(t.date) >= (SELECT DATEADD('day', -7, MAX(DATE(initial_transfer_time))) FROM {{ this }})
    {% endif %}
)
{% if is_incremental() %}
, solana_new_sellers AS (
    SELECT ds.seller_address, ds.seller_address_lower
    FROM solana_distinct_sellers ds
    LEFT JOIN existing_sellers es
        ON ds.seller_address_lower = es.seller_address_lower
    WHERE es.seller_address_lower IS NULL
)
, solana_existing_sellers AS (
    SELECT ds.seller_address, ds.seller_address_lower
    FROM solana_distinct_sellers ds
    INNER JOIN existing_sellers es
        ON ds.seller_address_lower = es.seller_address_lower
)
{% endif %}
, solana_new_seller_receivers AS (
    SELECT
        ds.seller_address
        , tt.tx_to AS receiver_address
        , MIN(tt.block_timestamp) AS initial_transfer_time
        , MIN_BY(tt.tx_id, tt.block_timestamp) AS tx_hash
    FROM {% if is_incremental() %}solana_new_sellers{% else %}solana_distinct_sellers{% endif %} ds
    INNER JOIN {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }} tt
        ON ds.seller_address_lower = LOWER(tt.tx_from)
    WHERE tt.mint IS NOT NULL 
        AND tt.amount IS NOT NULL 
        AND tt.amount > 0
    GROUP BY ds.seller_address, tt.tx_to
)
{% if is_incremental() %}
, solana_existing_seller_receivers AS (
    SELECT
        ds.seller_address
        , tt.tx_to AS receiver_address
        , MIN(tt.block_timestamp) AS initial_transfer_time
        , MIN_BY(tt.tx_id, tt.block_timestamp) AS tx_hash
    FROM solana_existing_sellers ds
    CROSS JOIN cutoff_date cd
    INNER JOIN {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }} tt
        ON ds.seller_address_lower = LOWER(tt.tx_from)
        AND tt.block_timestamp >= cd.cutoff_timestamp
    LEFT JOIN existing_seller_receivers esr
        ON ds.seller_address_lower = esr.seller_address_lower
        AND LOWER(tt.tx_to) = esr.receiver_address_lower
    WHERE tt.mint IS NOT NULL 
        AND tt.amount IS NOT NULL 
        AND tt.amount > 0
        AND esr.seller_address IS NULL  -- Exclude pairs that already exist
    GROUP BY ds.seller_address, tt.tx_to
)
, solana_seller_receivers AS (
    SELECT * FROM solana_new_seller_receivers
    UNION ALL
    SELECT * FROM solana_existing_seller_receivers
)
{% else %}
, solana_seller_receivers AS (
    SELECT * FROM solana_new_seller_receivers
)
{% endif %}

-- COMBINE ALL
, all_seller_receivers AS (
    SELECT
        seller_address
        , receiver_address
        , initial_transfer_time
        , tx_hash
    FROM base_seller_receivers

    UNION ALL

    SELECT
        seller_address
        , receiver_address
        , initial_transfer_time
        , tx_hash
    FROM polygon_seller_receivers

    UNION ALL

    SELECT
        seller_address
        , receiver_address
        , initial_transfer_time
        , tx_hash
    FROM solana_seller_receivers
)

SELECT
    seller_address
    , receiver_address
    , initial_transfer_time
    , tx_hash
FROM all_seller_receivers
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY seller_address, receiver_address 
    ORDER BY initial_transfer_time ASC
) = 1


