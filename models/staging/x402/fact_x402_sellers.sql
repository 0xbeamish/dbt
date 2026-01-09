{{
    config(
        materialized="incremental",
        unique_key=["seller_address", "receiver_address"],
        incremental_strategy="merge",
        snowflake_warehouse="X402_MD",
        cluster_by=["seller_address", "receiver_address"],
        on_schema_change="append_new_columns"
    )
}}

-- these are contract addresses that are not valid sellers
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
    -- OPTIMIZATION: 3-day lookback for late-arriving transfers (reduced from 7 days since model runs daily)
    -- This catches transfers that might arrive 1-3 days late in the source tables
    SELECT dateadd('day', -3, current_timestamp()) AS cutoff_timestamp
)
, incremental_date_cutoff AS (
    -- OPTIMIZATION: Pre-compute date cutoff to avoid repeated subquery calls
    -- OPTIMIZATION: Look back 1 day from MAX date to catch any sellers we might have missed
    -- If model runs daily, MAX date should be yesterday, so this looks at yesterday and today
    SELECT DATEADD('day', -1, COALESCE(MAX(DATE(initial_transfer_time)), DATEADD('day', -30, CURRENT_DATE()))) AS cutoff_date
    FROM {{ this }}
)
{% endif %}
-- BASE SELLERS
-- OPTIMIZATION: Pre-compute normalized seller addresses
-- OPTIMIZATION: Use date range filter (t.date >= DATE(...)) instead of DATE(t.date) for better index usage
, base_distinct_sellers AS (
    SELECT
        t.seller_address,
        LOWER(t.seller_address) AS seller_address_lower,
        MIN(t.date) AS first_seen_date
    FROM {{ ref('fact_x402_base_txns') }} t
    WHERE t.seller_address IS NOT NULL
        AND LOWER(t.buyer_address) NOT IN (SELECT addr_lower FROM excluded_addresses)
    {% if is_incremental() %}
        AND t.date >= (SELECT cutoff_date FROM incremental_date_cutoff)
    {% endif %}
    GROUP BY t.seller_address
)
{% if is_incremental() %}
, base_new_sellers AS (
    SELECT ds.seller_address, ds.seller_address_lower, ds.first_seen_date
    FROM base_distinct_sellers ds
    LEFT JOIN existing_sellers es
        ON ds.seller_address_lower = es.seller_address_lower
    WHERE es.seller_address_lower IS NULL
)
, base_existing_sellers AS (
    SELECT ds.seller_address, ds.seller_address_lower, ds.first_seen_date
    FROM base_distinct_sellers ds
    INNER JOIN existing_sellers es
        ON ds.seller_address_lower = es.seller_address_lower
)
{% endif %}
-- OPTIMIZATION: Pre-compute normalized transfer addresses to avoid repeated LOWER() calls
-- OPTIMIZATION: Add date filter to transfer join to limit scan window (use first_seen_date as lower bound)
, base_new_seller_receivers AS (
    SELECT
        ds.seller_address
        , tt.to_address AS receiver_address
        , MIN(tt.block_timestamp) AS initial_transfer_time
        , MIN_BY(tt.tx_hash, tt.block_timestamp) AS tx_hash
    FROM {% if is_incremental() %}base_new_sellers{% else %}base_distinct_sellers{% endif %} ds
    INNER JOIN {{ source('BASE_FLIPSIDE', 'ez_token_transfers') }} tt
        ON ds.seller_address_lower = LOWER(tt.from_address)
        -- OPTIMIZATION: Filter transfers to date range starting from seller's first appearance
        -- CRITICAL: Hard cutoff at x402 start date (2025-05-01) - no transfers before this
        AND DATE(tt.block_timestamp) >= GREATEST(ds.first_seen_date, DATE('2025-05-01'))
        AND DATE(tt.block_timestamp) >= DATE('2025-05-01')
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
        -- CRITICAL: Ensure we don't look before x402 start date (2025-05-01), even if cutoff_date is earlier
        AND tt.block_timestamp >= GREATEST(cd.cutoff_timestamp, TO_TIMESTAMP_NTZ('2025-05-01'))
        AND DATE(tt.block_timestamp) >= DATE('2025-05-01')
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
-- OPTIMIZATION: Use date range filter (t.date >= DATE(...)) instead of DATE(t.date) for better index usage
, polygon_distinct_sellers AS (
    SELECT
        t.seller_address,
        LOWER(t.seller_address) AS seller_address_lower,
        MIN(t.date) AS first_seen_date
    FROM {{ ref('fact_x402_polygon_txns') }} t
    WHERE t.seller_address IS NOT NULL
        AND LOWER(t.buyer_address) NOT IN (SELECT addr_lower FROM excluded_addresses)
    {% if is_incremental() %}
        AND t.date >= (SELECT cutoff_date FROM incremental_date_cutoff)
    {% endif %}
    GROUP BY t.seller_address
)
{% if is_incremental() %}
, polygon_new_sellers AS (
    SELECT ds.seller_address, ds.seller_address_lower, ds.first_seen_date
    FROM polygon_distinct_sellers ds
    LEFT JOIN existing_sellers es
        ON ds.seller_address_lower = es.seller_address_lower
    WHERE es.seller_address_lower IS NULL
)
, polygon_existing_sellers AS (
    SELECT ds.seller_address, ds.seller_address_lower, ds.first_seen_date
    FROM polygon_distinct_sellers ds
    INNER JOIN existing_sellers es
        ON ds.seller_address_lower = es.seller_address_lower
)
{% endif %}
-- OPTIMIZATION: Add date filter to transfer join to limit scan window
, polygon_new_seller_receivers AS (
    SELECT
        ds.seller_address
        , tt.to_address AS receiver_address
        , MIN(tt.block_timestamp) AS initial_transfer_time
        , MIN_BY(tt.tx_hash, tt.block_timestamp) AS tx_hash
    FROM {% if is_incremental() %}polygon_new_sellers{% else %}polygon_distinct_sellers{% endif %} ds
    INNER JOIN {{ source('POLYGON_FLIPSIDE', 'ez_token_transfers') }} tt
        ON ds.seller_address_lower = LOWER(tt.from_address)
        -- OPTIMIZATION: Filter transfers to date range starting from seller's first appearance
        -- CRITICAL: Hard cutoff at x402 start date (2025-05-01) - no transfers before this
        AND DATE(tt.block_timestamp) >= GREATEST(ds.first_seen_date, DATE('2025-05-01'))
        AND DATE(tt.block_timestamp) >= DATE('2025-05-01')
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
        -- CRITICAL: Ensure we don't look before x402 start date (2025-05-01), even if cutoff_date is earlier
        AND tt.block_timestamp >= GREATEST(cd.cutoff_timestamp, TO_TIMESTAMP_NTZ('2025-05-01'))
        AND DATE(tt.block_timestamp) >= DATE('2025-05-01')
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
-- OPTIMIZATION: Use date range filter (t.date >= DATE(...)) instead of DATE(t.date) for better index usage
, solana_distinct_sellers AS (
    SELECT
        t.seller_address,
        LOWER(t.seller_address) AS seller_address_lower,
        MIN(t.date) AS first_seen_date
    FROM {{ ref('fact_x402_solana_txns') }} t
    WHERE t.seller_address IS NOT NULL
        AND LOWER(t.buyer_address) NOT IN (SELECT addr_lower FROM excluded_addresses)
    {% if is_incremental() %}
        AND t.date >= (SELECT cutoff_date FROM incremental_date_cutoff)
    {% endif %}
    GROUP BY t.seller_address
)
{% if is_incremental() %}
, solana_new_sellers AS (
    SELECT ds.seller_address, ds.seller_address_lower, ds.first_seen_date
    FROM solana_distinct_sellers ds
    LEFT JOIN existing_sellers es
        ON ds.seller_address_lower = es.seller_address_lower
    WHERE es.seller_address_lower IS NULL
)
, solana_existing_sellers AS (
    SELECT ds.seller_address, ds.seller_address_lower, ds.first_seen_date
    FROM solana_distinct_sellers ds
    INNER JOIN existing_sellers es
        ON ds.seller_address_lower = es.seller_address_lower
)
{% endif %}
-- OPTIMIZATION: Add date filter to transfer join to limit scan window
, solana_new_seller_receivers AS (
    SELECT
        ds.seller_address
        , tt.tx_to AS receiver_address
        , MIN(tt.block_timestamp) AS initial_transfer_time
        , MIN_BY(tt.tx_id, tt.block_timestamp) AS tx_hash
    FROM {% if is_incremental() %}solana_new_sellers{% else %}solana_distinct_sellers{% endif %} ds
    INNER JOIN {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }} tt
        ON ds.seller_address_lower = LOWER(tt.tx_from)
        -- OPTIMIZATION: Filter transfers to date range starting from seller's first appearance
        -- CRITICAL: Hard cutoff at x402 start date (2025-05-01) - no transfers before this
        AND DATE(tt.block_timestamp) >= GREATEST(ds.first_seen_date, DATE('2025-05-01'))
        AND DATE(tt.block_timestamp) >= DATE('2025-05-01')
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
        -- CRITICAL: Ensure we don't look before x402 start date (2025-05-01), even if cutoff_date is earlier
        AND tt.block_timestamp >= GREATEST(cd.cutoff_timestamp, TO_TIMESTAMP_NTZ('2025-05-01'))
        AND DATE(tt.block_timestamp) >= DATE('2025-05-01')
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
-- CRITICAL: Final safety filter - exclude any rows with initial_transfer_time before x402 start date (2025-05-01)
WHERE DATE(initial_transfer_time) >= DATE('2025-05-01')
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY seller_address, receiver_address 
    ORDER BY initial_transfer_time ASC
) = 1


