{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_genesis_usdce_transfers",
    materialized="table",
    snowflake_warehouse='NEXT_GEN_XL',
    database="BRONZE",
    schema="OPTIMISM"
) }}

-- Bronze layer: Genesis USDC.e (bridged) token transfers for Optimism
-- Schema-aligned with bronze_optimism_events for seamless union in Silver
-- Synthetic Transfer events representing pre-existing USDC.e balances at mainnet launch (2021-11-11)
--
-- KEY FEATURE: override_decoded_log
-- Instead of encoding balance to hex (then decoding later), we pre-compute the decoded structure.
-- Downstream decoded_events can use IFF to bypass the UDF when has_override is true.
--
-- USDC.e Contract: 0x7f5c764cbc14f9669b88837ca1490cca17c31607 (6 decimals)

{% set usdce_contract = '0x7f5c764cbc14f9669b88837ca1490cca17c31607' %}

WITH raw_genesis AS (
    SELECT * FROM {{ ref("raw_optimism_genesis_usdce_transfers") }}
)

, indexed_balances AS (
    SELECT
        lower(to_address) AS to_address
        , balance_raw
        , row_number() OVER (ORDER BY to_address) AS event_index
        , md5(concat_ws('|', 'genesis', '{{ usdce_contract }}', to_address)) AS synthetic_tx_hash
    FROM raw_genesis
)

, chain_assignment AS (
    SELECT
        artemis_chain_id
        , chain
        , vm_type
    FROM {{ ref("gold_chains_metadata") }}
    WHERE chain = 'optimism'
        AND is_current = TRUE
)

SELECT
    -- Block context (genesis block)
    0::number(38, 0) AS block_number
    , '2021-11-11 00:00:00.000'::timestamp_ntz AS block_timestamp  -- Genesis timestamp (before first real block)
    , '2021-11-11'::date AS block_date
    -- Transaction context (synthetic)
    , '0x' || synthetic_tx_hash AS transaction_hash
    , 0::number(38, 0) AS transaction_index
    , event_index::number(38, 0) AS event_index
    -- Event identification
    , '{{ usdce_contract }}' AS contract_address
    -- Topics array for Transfer(address indexed from, address indexed to, uint256 value)
    , array_construct(
        '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef',  -- Transfer topic
        '0x0000000000000000000000000000000000000000000000000000000000000000',  -- from: null (mint)
        '0x000000000000000000000000' || substring(to_address, 3, 40)  -- to: holder (padded)
    ) AS topics
    , '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef' AS topic_0  -- Transfer event signature
    , '0x0000000000000000000000000000000000000000000000000000000000000000' AS topic_1  -- from: null address (mint)
    , '0x000000000000000000000000' || substring(to_address, 3, 40) AS topic_2  -- to: holder (padded)
    , NULL::varchar AS topic_3
    -- Data field: placeholder (actual value in override_decoded_log)
    , '0x' AS data
    , FALSE AS event_removed
    , '0x0000000000000000000000000000000000000000' AS tx_from_address  -- Genesis mint from null
    , '{{ usdce_contract }}' AS tx_to_address  -- Contract address
    , NULL::varchar AS origin_function_signature
    , TRUE AS tx_succeeded
    , NULL::varchar AS fact_event_logs_id
    -- Topic data concatenation (standard EVM pattern)
    , nullif(concat(
        '0000000000000000000000000000000000000000000000000000000000000000',  -- from (null, strip 0x)
        coalesce(substring(to_address, 3, 40), '')  -- to (strip 0x, no padding needed here)
    ), '') AS topic_data
    -- Chain metadata
    , c.artemis_chain_id
    , c.chain
    , c.vm_type
    -- Override pattern: Pre-computed decoded event data
    -- Used downstream in fact_evm_decoded_events to bypass UDF when has_override is true
    , TRUE AS has_override
    , 'genesis_transfer' AS override_event_type
    -- override_decoded_log: Flat JSON matching UDF output for Transfer event
    -- Keys: from, to, value (matches decode_evm_event_log_v5 output)
    , object_construct(
        'from', '0x0000000000000000000000000000000000000000',
        'to', to_address,
        'value', balance_raw
    ) AS override_decoded_log
    -- Metadata
    , 'genesis_landing' AS source_system
    , current_timestamp::timestamp_ntz AS ingested_at
    , current_timestamp::timestamp_ntz AS updated_at
    -- Row hash for incremental efficiency
    , md5(concat_ws('|',
        '{{ usdce_contract }}',
        '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef',
        '0x0000000000000000000000000000000000000000000000000000000000000000',
        '0x000000000000000000000000' || substring(to_address, 3, 40),
        coalesce(to_address, ''),
        coalesce(balance_raw::varchar, '')
    )) AS source_row_hash
FROM indexed_balances
CROSS JOIN chain_assignment c
