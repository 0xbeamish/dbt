{% set lookback_days = var('lookback_days', 3) %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key=["transaction_hash"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_timestamp')
    ],
    snowflake_warehouse='NEXTGEN_ABSTRACT_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ABSTRACT_SMALL', 'NEXTGEN_ABSTRACT_XL')],
    database="RAW",
    schema="ABSTRACT"
) }}

-- RAW layer: Incremental table over Goldsky parquet source with explicit type enforcement
-- Explicitly list columns to prevent schema drift and force errors on upstream changes
-- Incremental: 5-day lookback to ensure data availability
-- Test mode: Use --vars '{"test_mode": true}' to limit data to trailing 14 days
--            Or override with --vars '{"test_mode": true, "test_start_date": "2024-01-01", "test_end_date": "2024-01-02"}'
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
-- This avoids redundant JSON extraction and allows use of date_based_incremental_filter macro
with source_data as (
    select
        parquet_raw:transaction_hash::varchar(16777216) as transaction_hash,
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
        parquet_raw:block_timestamp::timestamp_ntz as block_timestamp,
        parquet_raw:receipt_cumulative_gas_used::varchar(16777216) as receipt_cumulative_gas_used,  -- Keep as string in RAW
        parquet_raw:receipt_gas_used::varchar(16777216) as receipt_gas_used,  -- Keep as string in RAW
        parquet_raw:receipt_contract_address::varchar(16777216) as receipt_contract_address,
        parquet_raw:receipt_status::varchar(16777216) as receipt_status,
        parquet_raw:receipt_effective_gas_price::varchar(16777216) as receipt_effective_gas_price,  -- Keep as string in RAW
        parquet_raw:receipt_root_hash::varchar(16777216) as receipt_root_hash,
        parquet_raw:receipt_l1_fee::varchar(16777216) as receipt_l1_fee,  -- Keep as string in RAW, may be empty
        parquet_raw:receipt_l1_gas_used::varchar(16777216) as receipt_l1_gas_used,  -- Keep as string in RAW, may be empty
        parquet_raw:receipt_l1_gas_price::varchar(16777216) as receipt_l1_gas_price,  -- Keep as string in RAW, may be empty
        parquet_raw:receipt_l1_fee_scalar::varchar(16777216) as receipt_l1_fee_scalar,  -- Keep as string in RAW, may be empty
        parquet_raw:receipt_l1_blob_base_fee::varchar(16777216) as receipt_l1_blob_base_fee,  -- Keep as string in RAW, may be empty
        parquet_raw:receipt_l1_blob_base_fee_scalar::number(38,0) as receipt_l1_blob_base_fee_scalar,
        parquet_raw:blob_versioned_hashes::varchar(16777216) as blob_versioned_hashes,
        parquet_raw:max_fee_per_blob_gas::varchar(16777216) as max_fee_per_blob_gas,  -- Keep as string in RAW, may be empty
        parquet_raw:receipt_l1_block_number::number(38,0) as receipt_l1_block_number,
        parquet_raw:receipt_l1_base_fee_scalar::number(38,0) as receipt_l1_base_fee_scalar,
        parquet_raw:gateway_fee::number(38,0) as gateway_fee,
        parquet_raw:fee_currency::varchar(16777216) as fee_currency,
        parquet_raw:gateway_fee_recipient::varchar(16777216) as gateway_fee_recipient,
        parquet_raw:id::varchar(16777216) as id  -- Goldsky internal ID
    from {{ source("PROD_LANDING", "raw_abstract_transactions_parquet") }}
)
select *
from source_data
{% if not is_incremental() %}

where 1=1

{% else %}

where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}

{% endif %}
  and {{ test_mode_filter(timestamp_column='block_timestamp') }}
qualify row_number() over (partition by transaction_hash order by block_timestamp desc) = 1

