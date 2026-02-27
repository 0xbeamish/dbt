{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_timestamp')],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_LINEA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_LINEA_SMALL', 'NEXTGEN_LINEA_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="RAW",
    schema="LINEA",
    group="linea"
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
--
-- NOTE: Linea parquet uses 'hash' for transaction_hash and Unix timestamp for block_timestamp


-- Column order matches Goldsky parquet structure for Linea
-- Extract from parquet_raw JSON column and cast to appropriate types
-- Note: Type casting is for type safety, NOT data transformation (no LOWER(), no value conversions, etc.)
--
-- PERFORMANCE OPTIMIZATION: Extract all fields once in CTE, then filter on extracted timestamp
-- This avoids redundant JSON extraction and allows use of date_based_incremental_filter macro
with source_data as (
    select
        parquet_raw:hash::varchar(16777216) as transaction_hash,  -- Linea uses 'hash' not 'transaction_hash'
        parquet_raw:nonce::varchar(16777216) as nonce,
        parquet_raw:block_hash::varchar(16777216) as block_hash,
        parquet_raw:block_number::number(38,0) as block_number,
        parquet_raw:transaction_index::number(38,0) as transaction_index,
        parquet_raw:from_address::varchar(16777216) as from_address,
        parquet_raw:to_address::varchar(16777216) as to_address,
        parquet_raw:value::varchar(16777216) as value,  -- Keep as string in RAW (may be large numbers)
        parquet_raw:gas::varchar(16777216) as gas,  -- Keep as string in RAW
        parquet_raw:gas_price::varchar(16777216) as gas_price,  -- Keep as string in RAW
        parquet_raw:input::varchar(16777216) as input,
        parquet_raw:max_fee_per_gas::varchar(16777216) as max_fee_per_gas,  -- May be empty string, keep as-is
        parquet_raw:max_priority_fee_per_gas::varchar(16777216) as max_priority_fee_per_gas,  -- May be empty string, keep as-is
        parquet_raw:transaction_type::varchar(16777216) as transaction_type,
        -- Linea uses Unix timestamp, convert to timestamp_ntz
        to_timestamp(parquet_raw:block_timestamp::number)::timestamp_ntz as block_timestamp,
        -- L1 fee fields (present in Goldsky parquet for all chains; always empty for Linea ZK rollup)
        parquet_raw:receipt_l1_fee::varchar(16777216) as receipt_l1_fee,
        parquet_raw:receipt_l1_gas_used::varchar(16777216) as receipt_l1_gas_used,
        parquet_raw:receipt_l1_gas_price::varchar(16777216) as receipt_l1_gas_price,
        parquet_raw:receipt_l1_fee_scalar::varchar(16777216) as receipt_l1_fee_scalar,
        parquet_raw:receipt_l1_blob_base_fee::varchar(16777216) as receipt_l1_blob_base_fee,
        -- EIP-4844 blob field (present in parquet; always empty for Linea)
        parquet_raw:max_fee_per_blob_gas::varchar(16777216) as max_fee_per_blob_gas,
        parquet_raw:id::varchar(16777216) as id,  -- Goldsky internal ID
        -- Audit timestamps (matches Bronze/Silver/Gold pattern)
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("PROD_LANDING", "raw_linea_transactions_parquet") }}
)
select *
from source_data
where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
qualify row_number() over (partition by transaction_hash order by block_timestamp desc) = 1
