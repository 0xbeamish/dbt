{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["block_number"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_timestamp')],
    merge_exclude_columns=["block_number", "ingested_at"],
    snowflake_warehouse='NEXTGEN_BERACHAIN_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_BERACHAIN_SMALL', 'NEXTGEN_BERACHAIN_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="RAW",
    schema="BERACHAIN",
    group="berachain"
) }}

-- RAW layer: Incremental table over Goldsky parquet source with explicit type enforcement
-- Explicitly list columns to prevent schema drift and force errors on upstream changes
-- Incremental: Uses get_lookback_days() for consistent date filtering
-- Dev runs: Use --vars '{"test_mode": true}' for 1-day window + small warehouse
-- Custom: Use --vars '{"lookback_days": 7}' to override window size
--
-- RAW layer rules:
-- - Type casting only: Extract from parquet_raw JSON and cast to appropriate types
-- - Preserve nulls: Don't coalesce to 0 or default values (that's Bronze layer responsibility)
--
-- NOTE: Berachain parquet uses standard 'block_number' and 'block_hash' field names
-- (unlike Ink/Unichain which use 'number'/'hash')


-- Column order matches Goldsky parquet structure
-- Extract from parquet_raw JSON column and cast to appropriate types
-- Note: Type casting is for type safety, NOT data transformation (no LOWER(), no value conversions, etc.)
--
-- PERFORMANCE OPTIMIZATION: Extract all fields once in CTE, then filter on extracted timestamp
-- This avoids redundant JSON extraction and allows use of date_based_incremental_filter macro
with source_data as (
    select
        -- Core identifiers (Berachain uses standard 'block_number'/'block_hash' field names)
        parquet_raw:block_number::number(38,0) as block_number,
        parquet_raw:block_hash::varchar(16777216) as block_hash,
        parquet_raw:block_timestamp::timestamp_ntz as block_timestamp,
        parquet_raw:id::varchar(16777216) as id,  -- Goldsky internal ID
        -- Block metadata
        parquet_raw:parent_hash::varchar(16777216) as parent_hash,
        parquet_raw:nonce::varchar(16777216) as nonce,
        parquet_raw:miner::varchar(16777216) as miner,
        parquet_raw:sha3_uncles::varchar(16777216) as sha3_uncles,
        parquet_raw:extra_data::varchar(16777216) as extra_data,
        parquet_raw:size::varchar(16777216) as size,  -- Keep as string in RAW
        parquet_raw:difficulty::varchar(16777216) as difficulty,  -- Keep as string in RAW
        parquet_raw:total_difficulty::varchar(16777216) as total_difficulty,  -- Keep as string in RAW
        -- Gas fields
        parquet_raw:gas_limit::varchar(16777216) as gas_limit,  -- Keep as string in RAW
        parquet_raw:gas_used::varchar(16777216) as gas_used,  -- Keep as string in RAW
        parquet_raw:base_fee_per_gas::varchar(16777216) as base_fee_per_gas,  -- EIP-1559 (hex)
        parquet_raw:blob_gas_used::varchar(16777216) as blob_gas_used,  -- EIP-4844 (hex)
        parquet_raw:excess_blob_gas::varchar(16777216) as excess_blob_gas,  -- EIP-4844 (hex)
        -- State roots
        parquet_raw:state_root::varchar(16777216) as state_root,
        parquet_raw:transactions_root::varchar(16777216) as transactions_root,
        parquet_raw:receipts_root::varchar(16777216) as receipts_root,
        -- Other
        parquet_raw:logs_bloom::varchar(16777216) as logs_bloom,
        parquet_raw:transaction_count::number(38,0) as transaction_count,
        parquet_raw:withdrawals::variant as withdrawals,
        parquet_raw:withdrawals_root::varchar(16777216) as withdrawals_root,
        -- Audit timestamps (matches Bronze/Silver/Gold pattern)
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("PROD_LANDING", "raw_berachain_blocks_parquet") }}
)
select *
from source_data
-- Defensive: Goldsky can send stub rows with NULL block_timestamp (e.g., genesis block placeholder).
-- On --full-refresh the date filter becomes 1=1, so stubs must be explicitly excluded.
where block_timestamp is not null
    and {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}
qualify row_number() over (partition by block_number order by block_timestamp desc) = 1
