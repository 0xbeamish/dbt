{% set lookback_days = var('lookback_days', 3) %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["block_number"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_timestamp')
    ],
    snowflake_warehouse='NEXTGEN_ETHEREUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ETHEREUM_SMALL', 'NEXTGEN_ETHEREUM_XL')],
    database="RAW",
    schema="ETHEREUM"
) }}

-- RAW layer: Incremental table over Flipside source with explicit type enforcement
-- Explicitly list columns to prevent schema drift and force errors on upstream changes
-- Incremental: 5-day lookback to ensure data availability
-- Test mode: Use --vars '{"test_mode": true}' to limit data to last 14 days
--            Or override with --vars '{"test_mode": true, "test_start_date": "2024-01-01", "test_end_date": "2024-01-02"}'


-- Column order matches Flipside fact_blocks CSV exactly (from flipside_blocks.csv)
-- Explicit type casting to enforce schema contract from Flipside
select
    block_number::number(38,0) as block_number,
    block_hash::varchar(16777216) as block_hash,
    block_timestamp::timestamp_ntz(9) as block_timestamp,
    network::varchar(7) as network,
    tx_count::number(18,0) as tx_count,
    size::number(38,0) as size,
    miner::varchar(16777216) as miner,
    mix_hash::varchar(16777216) as mix_hash,
    extra_data::varchar(16777216) as extra_data,
    parent_hash::varchar(16777216) as parent_hash,
    gas_used::number(38,0) as gas_used,
    gas_limit::number(38,0) as gas_limit,
    base_fee_per_gas::number(38,0) as base_fee_per_gas,
    blob_gas_used::number(38,0) as blob_gas_used,
    excess_blob_gas::number(38,0) as excess_blob_gas,
    difficulty::number(38,0) as difficulty,
    sha3_uncles::varchar(16777216) as sha3_uncles,
    uncle_blocks::variant as uncle_blocks,
    nonce::number(38,0) as nonce,
    receipts_root::varchar(16777216) as receipts_root,
    state_root::varchar(16777216) as state_root,
    transactions_root::varchar(16777216) as transactions_root,
    logs_bloom::varchar(16777216) as logs_bloom,
    parent_beacon_block_root::varchar(16777216) as parent_beacon_block_root,
    withdrawals::variant as withdrawals,
    withdrawals_root::varchar(16777216) as withdrawals_root,
    requests_hash::varchar(16777216) as requests_hash,
    fact_blocks_id::varchar(32) as fact_blocks_id
from {{ source("ETHEREUM_FLIPSIDE", "fact_blocks") }}
{% if not is_incremental() %}

where 1=1

{% else %}

where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}

{% endif %}
  and {{ test_mode_filter() }}

