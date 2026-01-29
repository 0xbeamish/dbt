{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_timestamp')
    ],
    merge_exclude_columns=["block_number", "ingested_at"],
    snowflake_warehouse='NEXTGEN_AVALANCHE_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_AVALANCHE_SMALL', 'NEXTGEN_AVALANCHE_XL')],
    database="RAW",
    schema="AVALANCHE"
) }}

-- RAW layer: Incremental table over Flipside source with explicit type enforcement
-- Explicitly list columns to prevent schema drift and force errors on upstream changes
-- Incremental: Uses get_lookback_days() for consistent date filtering
-- Dev runs: Use --vars '{"test_mode": true}' for 1-day window + small warehouse
-- Custom: Use --vars '{"lookback_days": 7}' to override window size


-- Column order matches standardized schema
-- Explicit type casting to enforce schema contract from Flipside
-- Note: Avalanche source may lack some Ethereum-specific columns (EIP-4844, Beacon Chain)
-- These are NULL-padded for schema compatibility
select
    block_number::number(38,0) as block_number,
    block_hash::varchar(16777216) as block_hash,
    block_timestamp::timestamp_ntz(9) as block_timestamp,
    network::varchar(16) as network,
    tx_count::number(18,0) as tx_count,
    size::number(38,0) as size,
    miner::varchar(16777216) as miner,
    mix_hash::varchar(16777216) as mix_hash,
    extra_data::varchar(16777216) as extra_data,
    parent_hash::varchar(16777216) as parent_hash,
    gas_used::number(38,0) as gas_used,
    gas_limit::number(38,0) as gas_limit,
    base_fee_per_gas::number(38,0) as base_fee_per_gas,
    -- EIP-4844 blob columns - NULL for Avalanche (not supported)
    null::number(38,0) as blob_gas_used,
    null::number(38,0) as excess_blob_gas,
    difficulty::number(38,0) as difficulty,
    sha3_uncles::varchar(16777216) as sha3_uncles,
    uncle_blocks::variant as uncle_blocks,
    nonce::number(38,0) as nonce,
    receipts_root::varchar(16777216) as receipts_root,
    state_root::varchar(16777216) as state_root,
    transactions_root::varchar(16777216) as transactions_root,
    logs_bloom::varchar(16777216) as logs_bloom,
    -- Beacon Chain columns - NULL for Avalanche (no Beacon Chain)
    null::varchar(16777216) as parent_beacon_block_root,
    null::variant as withdrawals,
    null::varchar(16777216) as withdrawals_root,
    -- Prague upgrade - NULL for Avalanche
    null::varchar(16777216) as requests_hash,
    fact_blocks_id::varchar(32) as fact_blocks_id,
    -- Audit timestamps (matches Bronze/Silver/Gold pattern)
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("AVALANCHE_FLIPSIDE", "fact_blocks") }}
where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
