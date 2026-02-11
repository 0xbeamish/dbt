{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key=["transaction_hash"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_timestamp')
    ],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_UNICHAIN_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_UNICHAIN_SMALL', 'NEXTGEN_UNICHAIN_XL')],
    database="RAW",
    schema="UNICHAIN"
) }}

-- RAW layer: Incremental table over Goldsky parquet source with explicit type enforcement
-- Explicitly list columns to prevent schema drift and force errors on upstream changes
-- Incremental: Uses get_lookback_days() for consistent date filtering
--
-- RAW layer rules:
-- - No renames: Keep original field names from source
-- - Type casting only: Extract from parquet_raw JSON and cast to appropriate types
-- - Preserve nulls: Don't coalesce to 0 or default values (that's Bronze layer responsibility)


with source_data as (
    select
        parquet_raw:transaction_hash::varchar(16777216) as transaction_hash,
        parquet_raw:nonce::varchar(16777216) as nonce,
        parquet_raw:block_hash::varchar(16777216) as block_hash,
        parquet_raw:block_number::number(38,0) as block_number,
        parquet_raw:transaction_index::number(38,0) as transaction_index,
        parquet_raw:from_address::varchar(16777216) as from_address,
        parquet_raw:to_address::varchar(16777216) as to_address,
        parquet_raw:value::varchar(16777216) as value,
        parquet_raw:gas::varchar(16777216) as gas,
        parquet_raw:gas_price::varchar(16777216) as gas_price,
        parquet_raw:input::varchar(16777216) as input,
        parquet_raw:max_fee_per_gas::varchar(16777216) as max_fee_per_gas,
        parquet_raw:max_priority_fee_per_gas::varchar(16777216) as max_priority_fee_per_gas,
        parquet_raw:transaction_type::varchar(16777216) as transaction_type,
        parquet_raw:block_timestamp::timestamp_ntz as block_timestamp,
        parquet_raw:receipt_cumulative_gas_used::varchar(16777216) as receipt_cumulative_gas_used,
        parquet_raw:receipt_gas_used::varchar(16777216) as receipt_gas_used,
        parquet_raw:receipt_contract_address::varchar(16777216) as receipt_contract_address,
        parquet_raw:receipt_status::varchar(16777216) as receipt_status,
        parquet_raw:receipt_effective_gas_price::varchar(16777216) as receipt_effective_gas_price,
        parquet_raw:receipt_root_hash::varchar(16777216) as receipt_root_hash,
        -- L1/OP-Stack fee fields (Goldsky superset)
        parquet_raw:receipt_l1_fee::varchar(16777216) as receipt_l1_fee,
        parquet_raw:receipt_l1_gas_used::varchar(16777216) as receipt_l1_gas_used,
        parquet_raw:receipt_l1_gas_price::varchar(16777216) as receipt_l1_gas_price,
        parquet_raw:receipt_l1_fee_scalar::varchar(16777216) as receipt_l1_fee_scalar,
        parquet_raw:receipt_l1_blob_base_fee::varchar(16777216) as receipt_l1_blob_base_fee,
        parquet_raw:receipt_l1_blob_base_fee_scalar::number(38,0) as receipt_l1_blob_base_fee_scalar,
        parquet_raw:blob_versioned_hashes::varchar(16777216) as blob_versioned_hashes,
        parquet_raw:max_fee_per_blob_gas::varchar(16777216) as max_fee_per_blob_gas,
        parquet_raw:receipt_l1_block_number::number(38,0) as receipt_l1_block_number,
        parquet_raw:receipt_l1_base_fee_scalar::number(38,0) as receipt_l1_base_fee_scalar,
        -- Celo-specific fields (Goldsky superset, typically empty for OP Stack)
        parquet_raw:gateway_fee::number(38,0) as gateway_fee,
        parquet_raw:fee_currency::varchar(16777216) as fee_currency,
        parquet_raw:gateway_fee_recipient::varchar(16777216) as gateway_fee_recipient,
        parquet_raw:id::varchar(16777216) as id,
        -- Audit timestamps
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("PROD_LANDING", "raw_unichain_transactions_parquet") }}
)
select *
from source_data
where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}
qualify row_number() over (partition by transaction_hash order by block_timestamp desc) = 1
