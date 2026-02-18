{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["buyer_address", "seller_address", "date"],
        snowflake_warehouse="X402_MD",
        cluster_by=["date"],
        on_schema_change="append_new_columns"
    )
}}

/*
    Avalanche wash trading detection - funding paths from sellers to buyers.

    Uses persistent intermediate tables:
    - int_x402_seller_outflows_avalanche: aggregated transfers FROM sellers
    - int_x402_buyer_inflows_avalanche: aggregated transfers TO buyers

    Depth-1: Direct seller -> buyer transfer
    Depth-2: Seller -> intermediary -> buyer (excludes exchanges/bridges)
*/

{% set excluded_intermediaries_exists = load_relation(ref('dim_x402_excluded_intermediaries')) is not none %}

WITH x402_pairs AS (
    SELECT DISTINCT
        LOWER(buyer_address) AS buyer_address,
        LOWER(seller_address) AS seller_address,
        date
    FROM {{ ref('fact_x402_avalanche_txns') }}
    WHERE amount_usd > 0
        AND date >= '{{ var('backfill_start_date', (modules.datetime.date.today() - modules.datetime.timedelta(days=1)).isoformat()) }}'::DATE
        AND date < DATEADD('day', 1, '{{ var('backfill_end_date', (modules.datetime.date.today() - modules.datetime.timedelta(days=1)).isoformat()) }}'::DATE)
)

, excluded_intermediaries AS (
    {% if excluded_intermediaries_exists %}
    -- Cast to VARCHAR to avoid type inference issues with empty seeds
    SELECT LOWER(address::VARCHAR) AS address_lower
    FROM {{ ref('dim_x402_excluded_intermediaries') }}
    WHERE chain = 'avalanche' OR chain IS NULL
    {% else %}
    SELECT NULL::VARCHAR AS address_lower WHERE FALSE
    {% endif %}
)

-- Aggregate seller outflows across the 7-day lookback window
, seller_outflows_agg AS (
    SELECT
        from_address,
        to_address,
        MIN(min_ts) AS min_ts,
        MAX(max_ts) AS max_ts
    FROM {{ ref('int_x402_seller_outflows_avalanche') }}
    WHERE transfer_date >= DATEADD('day', -7, '{{ var('backfill_start_date', (modules.datetime.date.today() - modules.datetime.timedelta(days=1)).isoformat()) }}'::DATE)
      AND transfer_date < DATEADD('day', 1, '{{ var('backfill_end_date', (modules.datetime.date.today() - modules.datetime.timedelta(days=1)).isoformat()) }}'::DATE)
    GROUP BY from_address, to_address
)

-- Aggregate buyer inflows across the 7-day lookback window
, buyer_inflows_agg AS (
    SELECT
        from_address,
        to_address,
        MIN(min_ts) AS min_ts,
        MAX(max_ts) AS max_ts
    FROM {{ ref('int_x402_buyer_inflows_avalanche') }}
    WHERE transfer_date >= DATEADD('day', -7, '{{ var('backfill_start_date', (modules.datetime.date.today() - modules.datetime.timedelta(days=1)).isoformat()) }}'::DATE)
      AND transfer_date < DATEADD('day', 1, '{{ var('backfill_end_date', (modules.datetime.date.today() - modules.datetime.timedelta(days=1)).isoformat()) }}'::DATE)
    GROUP BY from_address, to_address
)

-- Depth-1: Seller sent directly to buyer
, depth1 AS (
    SELECT
        p.buyer_address,
        p.seller_address,
        p.date,
        1 AS funding_depth
    FROM x402_pairs p
    WHERE EXISTS (
        SELECT 1 FROM seller_outflows_agg so
        WHERE so.from_address = p.seller_address
          AND so.to_address = p.buyer_address
          AND so.max_ts >= DATEADD('day', -7, p.date)
          AND so.min_ts < p.date
    )
)

-- Depth-2: Seller -> intermediary -> buyer
, depth2 AS (
    SELECT
        p.buyer_address,
        p.seller_address,
        p.date,
        2 AS funding_depth
    FROM x402_pairs p
    WHERE EXISTS (
        SELECT 1
        FROM seller_outflows_agg so
        INNER JOIN buyer_inflows_agg bi
            ON so.to_address = bi.from_address  -- same intermediary
            AND so.min_ts < bi.max_ts  -- valid temporal ordering possible
        WHERE so.from_address = p.seller_address
          AND bi.to_address = p.buyer_address
          AND so.max_ts >= DATEADD('day', -7, p.date)
          AND bi.min_ts < p.date
          AND so.to_address NOT IN (SELECT address_lower FROM excluded_intermediaries WHERE address_lower IS NOT NULL)
    )
    -- Exclude pairs already found in depth-1
    AND NOT EXISTS (
        SELECT 1 FROM depth1 d1
        WHERE d1.buyer_address = p.buyer_address
          AND d1.seller_address = p.seller_address
          AND d1.date = p.date
    )
)

, all_funded AS (
    SELECT buyer_address, seller_address, date, funding_depth FROM depth1
    UNION ALL
    SELECT buyer_address, seller_address, date, funding_depth FROM depth2
)

SELECT
    buyer_address,
    seller_address,
    'avalanche' AS chain,
    date,
    MIN(funding_depth) AS funding_depth
FROM all_funded
GROUP BY buyer_address, seller_address, date
