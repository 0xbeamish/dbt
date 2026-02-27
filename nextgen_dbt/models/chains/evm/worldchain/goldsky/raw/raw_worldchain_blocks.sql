{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["block_number"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_timestamp')],
    merge_exclude_columns=["block_number", "ingested_at"],
    snowflake_warehouse='NEXTGEN_WORLDCHAIN_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_WORLDCHAIN_SMALL', 'NEXTGEN_WORLDCHAIN_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="RAW",
    schema="WORLDCHAIN",
    group="worldchain"
) }}

-- RAW layer: Incremental table over Goldsky parquet source with explicit type enforcement
-- Explicitly list columns to prevent schema drift and force errors on upstream changes
-- Incremental: Uses get_lookback_days() for consistent date filtering
-- Dev runs: Use --vars '{"test_mode": true}' for 1-day window + small warehouse
-- Custom: Use --vars '{"lookback_days": 7}' to override window size
--
-- RAW layer rules:
-- - No renames: Keep original field names from source
-- - Type casting only: Extract from parquet_raw JSON and cast to appropriate types
-- - Preserve nulls: Don't coalesce to 0 or default values (that's Bronze layer responsibility)


-- Column order matches Goldsky parquet structure
-- Extract from parquet_raw JSON column and cast to appropriate types
-- Note: Type casting is for type safety, NOT data transformation (no LOWER(), no value conversions, etc.)
--
-- PERFORMANCE OPTIMIZATION: Extract all fields once in CTE, then filter on extracted timestamp
-- This avoids redundant JSON extraction and allows use of build_date_cte_filter macro
with source_data as (
    select
        -- Core identifiers (use parquet field names exactly)
        parquet_raw:number::number(38,0) as block_number,
        parquet_raw:hash::varchar(16777216) as block_hash,
        parquet_raw:block_timestamp::timestamp_ntz as block_timestamp,
        parquet_raw:id::varchar(16777216) as id,  -- Goldsky internal ID
        -- Block metadata
        parquet_raw:parent_hash::varchar(16777216) as parent_hash,
        parquet_raw:nonce::varchar(16777216) as nonce,
        parquet_raw:miner::varchar(16777216) as miner,
        parquet_raw:difficulty::varchar(16777216) as difficulty,  -- Keep as string in RAW
        parquet_raw:extra_data::varchar(16777216) as extra_data,
        parquet_raw:size::varchar(16777216) as size,  -- Keep as string in RAW
        -- Gas fields
        parquet_raw:gas_limit::varchar(16777216) as gas_limit,  -- Keep as string in RAW
        parquet_raw:gas_used::varchar(16777216) as gas_used,  -- Keep as string in RAW
        parquet_raw:base_fee_per_gas::varchar(16777216) as base_fee_per_gas,  -- EIP-1559
        -- State roots
        parquet_raw:state_root::varchar(16777216) as state_root,
        parquet_raw:transactions_root::varchar(16777216) as transactions_root,
        parquet_raw:total_difficulty::varchar(16777216) as total_difficulty,  -- Keep as string in RAW
        parquet_raw:sha3_uncles::varchar(16777216) as sha3_uncles,
        parquet_raw:withdrawals_root::varchar(16777216) as withdrawals_root,
        -- Other
        parquet_raw:logs_bloom::varchar(16777216) as logs_bloom,
        parquet_raw:transaction_count::number(38,0) as transaction_count,
        -- Snowpipe metadata (not in parquet_raw, top-level landing table columns)
        filename as filename_snowpipe,
        _load_timestamp_utc as load_timestamp_utc_snowpipe,
        -- Audit timestamps (matches Bronze/Silver/Gold pattern)
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("PROD_LANDING", "raw_worldchain_blocks_parquet") }}
)
select *
from source_data
where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
qualify row_number() over (partition by block_number order by block_timestamp desc) = 1
