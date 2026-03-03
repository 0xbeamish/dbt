{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key=["hash_hex"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["hash_hex", "ingested_at"],
    snowflake_warehouse='NEXTGEN_ZKSYNC_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ZKSYNC_SMALL', 'NEXTGEN_ZKSYNC_XL')],
    database="RAW",
    schema="ZKSYNC",
    group="zksync"
) }}

-- RAW layer: Incremental table over Dune source with explicit type enforcement
-- Explicitly list columns to prevent schema drift and force errors on upstream changes
-- Incremental: Uses get_lookback_days() for consistent date filtering
-- Dev runs: Use --vars '{"test_mode": true}' for 1-day window + small warehouse
-- Custom: Use --vars '{"lookback_days": 7}' to override window size
-- NOTE: ZkSync transactions have 28 cols vs Kaia's 30
-- ZkSync-specific: GAS_PRICE as NUMBER(19,0), L1_BATCH_NUMBER, L1_BATCH_TX_INDEX
-- Missing from Kaia: GAS_PRICE (FLOAT), GAS_PRICE_BINARY, FEE_PAYER/FEE_PAYER_HEX, CHAIN_ID


-- Column order matches Dune transactions table
-- Explicit type casting to enforce schema contract from Dune
-- Note: Type casting is for type safety, NOT data transformation (no LOWER(), no value conversions, etc.)
select
    block_time::timestamp_ntz as block_time,
    block_number::number(38,0) as block_number,
    value::varchar(16777216) as value,  -- Dune provides in scientific notation (e.g., 1.5e+20), keep AS-IS in RAW
    gas_limit::number(38,0) as gas_limit,
    gas_price::number(19,0) as gas_price,  -- ZkSync: NUMBER(19,0) (already in Wei), not FLOAT like Kaia
    gas_used::number(38,0) as gas_used,
    max_fee_per_gas::number(38,0) as max_fee_per_gas,
    max_priority_fee_per_gas::number(38,0) as max_priority_fee_per_gas,
    priority_fee_per_gas::number(38,0) as priority_fee_per_gas,
    nonce::number(38,0) as nonce,
    index::number(38,0) as index,
    success::boolean as success,
    "FROM"::varchar(16777216) as "from",  -- Reserved word, requires quoting; BINARY kept alongside _HEX
    from_hex::varchar(16777216) as from_hex,
    "TO"::varchar(16777216) as "to",  -- Reserved word, requires quoting; BINARY kept alongside _HEX
    to_hex::varchar(16777216) as to_hex,
    block_hash::varchar(16777216) as block_hash,  -- BINARY kept alongside _HEX; only _HEX used downstream
    block_hash_hex::varchar(16777216) as block_hash_hex,
    data::varchar(16777216) as data,  -- BINARY kept alongside _HEX; only _HEX used downstream
    data_hex::varchar(16777216) as data_hex,
    hash::varchar(16777216) as hash,  -- BINARY kept alongside _HEX; only _HEX used downstream
    hash_hex::varchar(16777216) as hash_hex,
    type::varchar(16777216) as type,
    access_list::variant as access_list,
    block_date::date as block_date,
    -- ZkSync-specific: L2 rollup batch metadata (not in Kaia)
    l1_batch_number::number(19,0) as l1_batch_number,
    l1_batch_tx_index::number(19,0) as l1_batch_tx_index,
    -- ZkSync does NOT have: value_binary, gas_price_binary, fee_payer/fee_payer_hex, chain_id
    -- Audit timestamps: Dune has no INSERTED/MODIFIED_TIMESTAMP; we generate our own for lineage tracking
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("ZKSYNC_DUNE", "transactions") }}
where {{ build_date_cte_filter(
    date_column='block_date',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
