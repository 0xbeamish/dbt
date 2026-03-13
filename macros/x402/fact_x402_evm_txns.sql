{#
    ============================================================================
    MACRO: fact_x402_evm_txns
    ============================================================================

    Generates fact_x402_<chain>_txns models for EVM-compatible chains.

    IMPORTANT: This macro is for EVM chains ONLY. Solana uses a completely
    different approach (facilitator signers instead of AuthorizationUsed events)
    and should NOT use this macro.

    ----------------------------------------------------------------------------
    HOW x402 WORKS ON EVM CHAINS
    ----------------------------------------------------------------------------

    x402 is a payment protocol that enables micropayments. On EVM chains, x402
    transactions are identified by the AuthorizationUsed event:

        Event Signature: 0x98de503528ee59b575ef0c0a2576a82497bfc029a5685b209e9ec333479b10a5

    The transaction's from_address is the "facilitator" - the entity that
    processed the payment. Known facilitators are stored in dim_x402_facilitators.
    Unknown facilitators are labeled as 'other'.

    ----------------------------------------------------------------------------
    OPTIMIZATION NOTES (March 2026)
    ----------------------------------------------------------------------------

    Key optimization: The incremental cutoff date is computed ONCE in a CTE
    and reused across all source table filters. This avoids 4 separate
    correlated subqueries to the target table.

    ----------------------------------------------------------------------------
    OUTPUT SCHEMA
    ----------------------------------------------------------------------------

    | Column              | Type      | Description                              |
    |---------------------|-----------|------------------------------------------|
    | date                | DATE      | Transaction date (UTC)                   |
    | tx_hash             | STRING    | Transaction hash                         |
    | event_index         | INTEGER   | Event index within transaction           |
    | chain               | STRING    | Chain name (e.g., 'base', 'arbitrum')    |
    | facilitator_address | STRING    | Address of the x402 facilitator          |
    | facilitator_name    | STRING    | Name of facilitator or 'other'           |
    | buyer_address       | STRING    | Address paying for the service           |
    | seller_address      | STRING    | Address receiving payment                |
    | token_address       | STRING    | Token contract address                   |
    | token_symbol        | STRING    | Token symbol (e.g., 'USDC')              |
    | amount_usd          | FLOAT     | Payment amount in USD                    |

    ----------------------------------------------------------------------------
    PARAMETERS
    ----------------------------------------------------------------------------

    chain (string, required):
        Chain identifier (e.g., 'base', 'arbitrum', 'polygon')

    facilitator_chains (list, required):
        List of chains to filter facilitators from dim_x402_facilitators.
        Usually matches [chain], but Polygon uses ['polygon', 'base'].

    launch_date (string, required):
        Date when x402 launched on this chain (e.g., '2025-05-01').
        Used to filter out events before x402 existed.

    events_config (dict, required):
        Configuration for the events source table.
        Keys:
          - type: 'ref' or 'source'
          - name: Model name (for ref) or [source_name, table_name] (for source)
          - tx_hash_col: Column for transaction hash (default: 'tx_hash')
          - topic_filter_col: Column for topic filtering (default: "topics[0]::STRING")
          - topic_filter_op: Comparison operator (default: '=')

    transactions_config (dict, required):
        Configuration for the transactions source table.
        Keys:
          - type: 'ref' or 'source'
          - name: Model name or [source_name, table_name]
          - tx_hash_col: Column for transaction hash (default: 'tx_hash')
          - from_address_col: Column for sender address (default: 'from_address')
          - block_timestamp_col: Column for timestamp (default: 'block_timestamp')

    token_transfers_config (dict, required):
        Configuration for the token transfers source table.
        Keys:
          - type: 'ref' or 'source'
          - name: Model name or [source_name, table_name]
          - tx_hash_col: Column for transaction hash (default: 'tx_hash')
          - amount_col: Column for transfer amount (default: 'amount')
          - from_address_col: Column for origin address (default: 'origin_from_address')
          - event_index_col: Column for event index, or none to use event's index
          - block_timestamp_col: Column for timestamp (default: 'block_timestamp')

    token_prices_model (string, required):
        Name of the int_x402_token_prices_<chain> model for price lookups.
        NOTE: Only ref() is supported (not source). This is always a dbt model.

    token_metadata_config (dict, required):
        Configuration for token metadata (symbols) source.
        Keys:
          - type: 'ref' or 'source'
          - name: Model name or [source_name, table_name]
          - address_col: Column for token address (default: 'address')
          - symbol_col: Column for token symbol (default: 'symbol')

    ----------------------------------------------------------------------------
    EXAMPLE USAGE
    ----------------------------------------------------------------------------

    {{ fact_x402_evm_txns(
        chain='base',
        facilitator_chains=['base'],
        launch_date='2025-05-01',
        events_config={
            'type': 'ref',
            'name': 'fact_base_events',
            'tx_hash_col': 'transaction_hash',
            'topic_filter_col': 'topic_zero'
        },
        transactions_config={
            'type': 'ref',
            'name': 'fact_base_transactions_v2'
        },
        token_transfers_config={
            'type': 'ref',
            'name': 'fact_base_token_transfers',
            'tx_hash_col': 'transaction_hash',
            'amount_col': 'amount_native',
            'from_address_col': 'from_address'
        },
        token_prices_model='int_x402_token_prices_base',
        token_metadata_config={
            'type': 'source',
            'name': ['BASE_FLIPSIDE', 'dim_contracts']
        }
    ) }}

    ----------------------------------------------------------------------------
    INCREMENTAL BEHAVIOR
    ----------------------------------------------------------------------------

    - Default: 3-day lookback from MAX(date) in the table
    - Override: Pass --vars '{"backfill_date": "2025-01-01"}' for custom start

    ----------------------------------------------------------------------------
    CHAIN-SPECIFIC NOTES
    ----------------------------------------------------------------------------

    | Chain     | Launch Date | Special Config                              |
    |-----------|-------------|---------------------------------------------|
    | Base      | 2025-05-01  | Uses ref() for events/transactions          |
    | Arbitrum  | 2025-10-21  | Uses source() for all Flipside tables       |
    | Polygon   | 2025-05-01  | Facilitator filter includes 'base' too      |
    | BSC       | 2025-10-25  | Uses source() for all Flipside tables       |
    | Avalanche | 2025-10-31  | Uses source() for all Flipside tables       |
    | Sei       | 2025-11-08  | Uses Dune source                            |

#}

{% macro fact_x402_evm_txns(
    chain,
    facilitator_chains,
    launch_date,
    events_config,
    transactions_config,
    token_transfers_config,
    token_prices_model,
    token_metadata_config
) %}

{# =========================================================================
   PARAMETER DEFAULTS
   ========================================================================= #}

{# Events config defaults #}
{% set events_tx_hash_col = events_config.get('tx_hash_col', 'tx_hash') %}
{% set events_topic_filter_col = events_config.get('topic_filter_col', "topics[0]::STRING") %}
{% set events_topic_filter_op = events_config.get('topic_filter_op', '=') %}

{# Transactions config defaults #}
{% set txn_tx_hash_col = transactions_config.get('tx_hash_col', 'tx_hash') %}
{% set txn_from_address_col = transactions_config.get('from_address_col', 'from_address') %}
{% set txn_block_timestamp_col = transactions_config.get('block_timestamp_col', 'block_timestamp') %}

{# Token transfers config defaults #}
{% set tt_tx_hash_col = token_transfers_config.get('tx_hash_col', 'tx_hash') %}
{% set tt_amount_col = token_transfers_config.get('amount_col', 'amount') %}
{% set tt_from_address_col = token_transfers_config.get('from_address_col', 'origin_from_address') %}
{% set tt_event_index_col = token_transfers_config.get('event_index_col', none) %}
{% set tt_block_timestamp_col = token_transfers_config.get('block_timestamp_col', 'block_timestamp') %}

{# Token metadata config defaults #}
{% set tm_address_col = token_metadata_config.get('address_col', 'address') %}
{% set tm_symbol_col = token_metadata_config.get('symbol_col', 'symbol') %}

{# =========================================================================
   BUILD SOURCE/REF EXPRESSIONS
   ========================================================================= #}

{% if events_config.get('type') == 'ref' %}
    {% set events_table = ref(events_config.name) %}
{% else %}
    {% set events_table = source(events_config.name[0], events_config.name[1]) %}
{% endif %}

{% if transactions_config.get('type') == 'ref' %}
    {% set transactions_table = ref(transactions_config.name) %}
{% else %}
    {% set transactions_table = source(transactions_config.name[0], transactions_config.name[1]) %}
{% endif %}

{% if token_transfers_config.get('type') == 'ref' %}
    {% set token_transfers_table = ref(token_transfers_config.name) %}
{% else %}
    {% set token_transfers_table = source(token_transfers_config.name[0], token_transfers_config.name[1]) %}
{% endif %}

{% if token_metadata_config.get('type') == 'ref' %}
    {% set token_metadata_table = ref(token_metadata_config.name) %}
{% else %}
    {% set token_metadata_table = source(token_metadata_config.name[0], token_metadata_config.name[1]) %}
{% endif %}

{# Build facilitator chain filter as SQL IN clause #}
{% set facilitator_chain_filter = "'" ~ facilitator_chains | join("', '") ~ "'" %}

{# =========================================================================
   SQL QUERY - OPTIMIZED VERSION

   Key optimization: Compute incremental cutoff ONCE in a CTE and reuse it
   across all source table filters. This eliminates 4 separate correlated
   subqueries to the target table.
   ========================================================================= #}

{% if is_incremental() %}
-- ============================================================================
-- CTE 0: INCREMENTAL_CUTOFF
-- Compute the incremental date cutoff ONCE to avoid repeated subqueries
-- ============================================================================
WITH incremental_cutoff AS (
    SELECT
        {% if var('backfill_date', none) %}
            '{{ var("backfill_date") }}'::timestamp AS cutoff_ts,
            '{{ var("backfill_date") }}'::date AS cutoff_date
        {% else %}
            DATEADD('day', -3, MAX(date)::timestamp) AS cutoff_ts,
            DATEADD('day', -3, MAX(date)) AS cutoff_date
        {% endif %}
    FROM {{ this }}
)
{% else %}
-- Full refresh: use launch date as cutoff
WITH incremental_cutoff AS (
    SELECT
        '{{ launch_date }}'::timestamp AS cutoff_ts,
        '{{ launch_date }}'::date AS cutoff_date
)
{% endif %}

-- ============================================================================
-- CTE 1: FACILITATORS
-- Pre-filter known facilitators for this chain to enable efficient joins
-- ============================================================================
, facilitators AS (
    SELECT
        facilitator_name
        , LOWER(facilitator_address) AS facilitator_address
    FROM {{ ref('dim_x402_facilitators') }}
    WHERE chain IN ({{ facilitator_chain_filter }})
)

-- ============================================================================
-- CTE 2: TOKEN_EVENTS
-- Find all AuthorizationUsed events (x402 payment events)
-- Event signature 0x98de5035... uniquely identifies x402 transactions on EVM
-- ============================================================================
, token_events AS (
    SELECT DISTINCT
        e.{{ events_tx_hash_col }} AS tx_hash
        , e.block_timestamp
        , e.event_index
    FROM {{ events_table }} e
    CROSS JOIN incremental_cutoff ic
    WHERE e.{{ events_topic_filter_col }} {{ events_topic_filter_op }} '0x98de503528ee59b575ef0c0a2576a82497bfc029a5685b209e9ec333479b10a5'
        AND DATE(e.block_timestamp) >= '{{ launch_date }}'
        AND e.block_timestamp >= ic.cutoff_ts
)

-- ============================================================================
-- CTE 3: TRANSACTIONS
-- Get facilitator address (from_address) for each transaction
-- The from_address of an x402 transaction is the facilitator
-- ============================================================================
, transactions AS (
    SELECT
        t.{{ txn_tx_hash_col }} AS tx_hash
        , LOWER(t.{{ txn_from_address_col }}) AS facilitator_address
    FROM {{ transactions_table }} t
    CROSS JOIN incremental_cutoff ic
    WHERE DATE(t.{{ txn_block_timestamp_col }}) >= '{{ launch_date }}'
        AND t.{{ txn_block_timestamp_col }} >= ic.cutoff_ts
)

-- ============================================================================
-- CTE 4: EVENTS_WITH_FACILITATORS
-- Join events to transactions to get facilitator info
-- LEFT JOIN to dim_x402_facilitators: unknown facilitators get 'other' label
-- ============================================================================
, events_with_facilitators AS (
    SELECT
        te.tx_hash
        , te.block_timestamp
        , te.event_index
        , t.facilitator_address
        , COALESCE(f.facilitator_name, 'other') AS facilitator_name
    FROM token_events te
    INNER JOIN transactions t
        ON te.tx_hash = t.tx_hash
    LEFT JOIN facilitators f
        ON t.facilitator_address = f.facilitator_address
)

-- ============================================================================
-- CTE 5: EVENTS_WITH_TRANSFERS
-- Join to token transfers to get payment details (amount, buyer, seller)
-- Filter out burns (to 0x0) and zero/null amounts
-- ============================================================================
, events_with_transfers AS (
    SELECT
        ewf.tx_hash
        , ewf.block_timestamp
        , LOWER(tt.contract_address) AS token_address
        , LOWER(tt.to_address) AS to_address
        , LOWER(tt.{{ tt_from_address_col }}) AS from_address
        , tt.{{ tt_amount_col }} AS amount
        , ewf.facilitator_address
        , ewf.facilitator_name
        {% if tt_event_index_col %}
        , COALESCE(tt.{{ tt_event_index_col }}, ewf.event_index) AS event_index
        {% else %}
        , ewf.event_index
        {% endif %}
    FROM events_with_facilitators ewf
    INNER JOIN {{ token_transfers_table }} tt
        ON ewf.tx_hash = tt.{{ tt_tx_hash_col }}
    CROSS JOIN incremental_cutoff ic
    WHERE DATE(tt.{{ tt_block_timestamp_col }}) >= '{{ launch_date }}'
        AND tt.{{ tt_block_timestamp_col }} >= ic.cutoff_ts
        AND tt.contract_address IS NOT NULL
        AND tt.{{ tt_amount_col }} IS NOT NULL
        AND tt.{{ tt_amount_col }} > 0
        AND LOWER(tt.to_address) != '0x0000000000000000000000000000000000000000'
)

-- ============================================================================
-- CTE 6: TOKEN_PRICES
-- Get daily token prices for USD conversion
-- Uses pre-materialized int_x402_token_prices_<chain> model
-- ============================================================================
, token_prices AS (
    SELECT
        date,
        contract_address,
        symbol,
        price
    FROM {{ ref(token_prices_model) }}
    WHERE date >= (SELECT cutoff_date FROM incremental_cutoff)
)

-- ============================================================================
-- CTE 7: TOKEN_METADATA
-- Get token symbols from chain's contract metadata
-- ============================================================================
, token_metadata AS (
    SELECT DISTINCT
        LOWER({{ tm_address_col }}) AS address_lower,
        {{ tm_symbol_col }} AS symbol
    FROM {{ token_metadata_table }}
)

-- ============================================================================
-- CTE 8: TRANSFERS_WITH_METADATA
-- Final assembly: join prices and metadata, calculate USD amounts
-- ============================================================================
, transfers_with_metadata AS (
    SELECT
        DATE(ewt.block_timestamp) AS date
        , ewt.tx_hash
        , ewt.block_timestamp
        , ewt.event_index
        , '{{ chain }}' AS chain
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

-- ============================================================================
-- FINAL SELECT
-- Deduplicate: keep one row per (tx_hash, event_index)
-- When multiple transfers exist, prefer the most recent by block_timestamp
-- ============================================================================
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

{% endmacro %}
