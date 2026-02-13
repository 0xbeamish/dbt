{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "event_index"],
        incremental_strategy="merge",
        snowflake_warehouse="X402_SM",
        cluster_by=["date", "facilitator_address"],
        on_schema_change="append_new_columns"
    )
}}

-- OPTIMIZATION: Pre-filter facilitators first to create a small lookup set
-- This allows early filtering of transfers by facilitator signers, avoiding full table scans
WITH facilitators AS (
    SELECT 
        facilitator_name
        , LOWER(facilitator_address) AS facilitator_address
    FROM {{ ref('dim_x402_facilitators') }}
    WHERE chain = 'solana'
)
-- OPTIMIZATION: Extract facilitator addresses as array for efficient filtering
, facilitator_addresses AS (
    SELECT ARRAY_AGG(facilitator_address) AS facilitator_list
    FROM facilitators
)
, transfers_with_facilitator AS (
    SELECT
        tt.tx_id AS tx_hash
        , tt.block_timestamp
        , tt.index AS event_index
        , LOWER(tt.mint) AS token_address_lower
        , tt.mint AS token_address
        , tt.tx_to AS to_address
        , tt.tx_from AS from_address
        , CASE 
            WHEN tt.signers[0]::STRING = tt.tx_from
            THEN LOWER(tt.signers[1]::STRING)
            ELSE LOWER(tt.signers[0]::STRING)
          END AS facilitator_address_lower
        , tt.amount AS amount_native
    FROM {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }} tt
    INNER JOIN facilitators f
        ON (
            CASE 
                WHEN tt.signers[0]::STRING = tt.tx_from
                THEN LOWER(tt.signers[1]::STRING)
                ELSE LOWER(tt.signers[0]::STRING)
            END = f.facilitator_address
        )
    WHERE DATE(tt.block_timestamp) >= '2025-10-01' -- when x402 was launched on Solana
        AND tt.mint IS NOT NULL 
        AND tt.amount IS NOT NULL 
        AND tt.amount > 0
        AND ARRAY_SIZE(tt.signers) <= 2
        {% if is_incremental() %}
            -- Use backfill_date if provided, otherwise 3-day lookback
            {% if var('backfill_date', none) %}
                AND tt.block_timestamp >= '{{ var("backfill_date") }}'::timestamp
            {% else %}
                AND tt.block_timestamp > (SELECT DATEADD('day', -3, MAX(date)::timestamp) FROM {{ this }})
            {% endif %}
        {% endif %}
)
, filtered_transfers AS (
    SELECT
        twf.*
        , f.facilitator_name
    FROM transfers_with_facilitator twf
    INNER JOIN facilitators f
        ON twf.facilitator_address_lower = f.facilitator_address
)
-- OPTIMIZATION: Use pre-materialized intermediate price model instead of macro
, token_prices AS (
    SELECT
        date,
        contract_address,
        symbol,
        price
    FROM {{ ref('int_x402_token_prices_solana') }}
    {% if is_incremental() %}
        {% if var('backfill_date', none) %}
            WHERE date >= '{{ var("backfill_date") }}'::date
        {% else %}
            WHERE date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
        {% endif %}
    {% endif %}
)
-- OPTIMIZATION: Pre-compute token metadata with normalized address
, token_metadata AS (
    SELECT DISTINCT
        LOWER(address) AS address_lower,
        name
    FROM {{ ref('dim_flipside_solana_contracts') }}
)

SELECT
    DATE_TRUNC('day', ft.block_timestamp) AS date
    , ft.tx_hash
    , ft.event_index
    , 'solana' AS chain
    , ft.facilitator_address_lower AS facilitator_address
    , ft.facilitator_name
    , ft.from_address AS buyer_address
    , ft.to_address AS seller_address
    , ft.token_address
    , CASE 
        WHEN ft.token_address = 'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v' THEN 'USDC'
        ELSE COALESCE(token_meta.name, p.symbol)
      END AS token_symbol
    , ft.amount_native * COALESCE(p.price, 0) AS amount_usd
FROM filtered_transfers ft
LEFT JOIN token_prices p 
    ON DATE(ft.block_timestamp) = p.date 
    AND ft.token_address_lower = p.contract_address
LEFT JOIN token_metadata token_meta
    ON ft.token_address_lower = token_meta.address_lower
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY ft.tx_hash, ft.event_index
    ORDER BY ft.block_timestamp DESC
) = 1

