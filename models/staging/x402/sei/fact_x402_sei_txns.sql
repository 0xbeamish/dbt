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

-- OPTIMIZATION: Pre-filter facilitators first to enable early filtering
WITH facilitators AS (
    SELECT
        facilitator_name
        , LOWER(facilitator_address) AS facilitator_address
    FROM {{ ref('dim_x402_facilitators') }}
    WHERE chain = 'sei'
)
-- OPTIMIZATION: Filter events first, then join to transactions to get facilitator addresses early
, token_events AS (
    SELECT DISTINCT
        e.transaction_hash AS tx_hash
        , e.block_timestamp
        , e.topics
        , e.event_index
    FROM {{ ref('fact_sei_events') }} e
    WHERE e.topic_zero = '0x98de503528ee59b575ef0c0a2576a82497bfc029a5685b209e9ec333479b10a5' -- represents AuthorizationUsed event
        AND DATE(e.block_timestamp) >= '2025-11-08' -- when x402 launched on Sei
        {% if is_incremental() %}
            -- Use backfill_date if provided, otherwise 3-day lookback
            {% if var('backfill_date', none) %}
                AND e.block_timestamp >= '{{ var("backfill_date") }}'::timestamp
            {% else %}
                AND e.block_timestamp > (SELECT DATEADD('day', -3, MAX(date)::timestamp) FROM {{ this }})
            {% endif %}
        {% endif %}
)
-- OPTIMIZATION: Pre-compute transactions with normalized facilitator addresses
, transactions AS (
    SELECT
        hash_hex AS tx_hash
        , LOWER(from_hex) AS facilitator_address
        , CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', block_time) AS block_timestamp
    FROM {{ source('sei_dune', 'transactions') }}
    {% if is_incremental() %}
        {% if var('backfill_date', none) %}
            WHERE block_time >= '{{ var("backfill_date") }}'::timestamp
        {% else %}
            WHERE block_time > (SELECT DATEADD('day', -3, MAX(date)::timestamp) FROM {{ this }})
        {% endif %}
    {% endif %}
)
-- OPTIMIZATION: Join events to transactions early to filter by facilitator before joining transfers
, events_with_facilitators AS (
    SELECT
        te.tx_hash
        , te.block_timestamp
        , te.topics
        , te.event_index
        , t.facilitator_address
        , f.facilitator_name
    FROM token_events te
    INNER JOIN transactions t
        ON te.tx_hash = t.tx_hash
    INNER JOIN facilitators f
        ON t.facilitator_address = f.facilitator_address
)
-- OPTIMIZATION: Join transfers only for events that have valid facilitators
, events_with_transfers AS (
    SELECT
        ewf.tx_hash
        , ewf.block_timestamp
        , LOWER(tt.contract_address) AS token_address
        , LOWER(tt.to_address) AS to_address
        , LOWER(tt.from_address) AS from_address
        , tt.amount_native AS amount
        , ewf.facilitator_address
        , ewf.facilitator_name
        , ewf.topics
        , COALESCE(tt.event_index, ewf.event_index) AS event_index
    FROM events_with_facilitators ewf
    INNER JOIN {{ ref('fact_sei_evm_token_transfers') }} tt
        ON ewf.tx_hash = tt.transaction_hash
    WHERE tt.contract_address IS NOT NULL
        AND tt.amount_native IS NOT NULL
        AND tt.amount_native > 0
        AND LOWER(tt.to_address) != '0x0000000000000000000000000000000000000000'
)
-- OPTIMIZATION: Use pre-materialized intermediate price model instead of macro
, token_prices AS (
    SELECT
        date,
        contract_address,
        symbol,
        price
    FROM {{ ref('int_x402_token_prices_sei') }}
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
        LOWER(contract_address) AS address_lower,
        symbol
    FROM {{ ref('fact_sei_stablecoin_contracts') }}
)
, transfers_with_metadata AS (
    SELECT
    DATE(ewt.block_timestamp) AS date
    , ewt.tx_hash
        , ewt.block_timestamp
        , ewt.event_index
        , 'sei' AS chain
        , ewt.facilitator_address
        , ewt.facilitator_name
        , ewt.from_address AS buyer_address
        , ewt.to_address AS seller_address
    , ewt.token_address
    , COALESCE(token_meta.symbol, p.symbol) AS token_symbol
        , ewt.amount
        , COALESCE(p.price, 0) AS price
    , ewt.amount * COALESCE(p.price, 0) AS amount_usd
FROM events_with_transfers ewt
LEFT JOIN token_prices p
    ON DATE(ewt.block_timestamp) = p.date
        AND ewt.token_address = p.contract_address
    LEFT JOIN token_metadata token_meta
        ON ewt.token_address = token_meta.address_lower
)

SELECT
    date
    , tx_hash
    , event_index
    , chain
    , facilitator_address
    , facilitator_name
    , buyer_address
    , seller_address
    , token_address
    , token_symbol
    , amount_usd
FROM transfers_with_metadata
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY tx_hash, event_index
    ORDER BY block_timestamp DESC
) = 1
