{{ config(
    alias="fact_l1_transactions",
    materialized="view",
    snowflake_warehouse='NEXTGEN_CELO_SMALL',
    database="RAW",
    schema="CELO",
    group="celo"
) }}

-- RAW layer: View over historical Celo L1 transactions parquet (blocks < 31,056,500)
-- Goldsky had data quality issues with gas_price/fee_currency in early versions
-- This L1 backup parquet contains corrected transaction rows
-- Static data: materialized as view (same pattern as Ethereum genesis)
--
-- RAW layer rules:
-- - No renames: Keep original field names from source
-- - Type casting only: Extract from parquet_raw JSON and cast to appropriate types
-- - Preserve nulls: Don't coalesce to 0 or default values (that's Bronze layer responsibility)
--
-- Note: This parquet does NOT contain L2 fields (receipt_l1_*), blob fields,
-- gateway_fee/gateway_fee_recipient, or receipt_contract_address/receipt_root_hash
-- These are NULL-padded in Bronze for schema alignment


with source_data as (
    select
        parquet_raw:transaction_hash::varchar(16777216) as transaction_hash,
        parquet_raw:nonce::varchar(16777216) as nonce,
        parquet_raw:block_hash::varchar(16777216) as block_hash,
        parquet_raw:block_number::number(38,0) as block_number,
        parquet_raw:transaction_index::varchar(16777216) as transaction_index,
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
        parquet_raw:receipt_effective_gas_price::varchar(16777216) as receipt_effective_gas_price,
        parquet_raw:receipt_status::varchar(16777216) as receipt_status,
        -- REMOVED: fee_currency is a phantom column (not in L1 parquet, silently returns NULL)
        -- fee_currency exists in the main Celo transactions parquet but not this L1 backup parquet
        parquet_raw:id::varchar(16777216) as id,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("PROD_LANDING", "raw_celo_l1_transactions_31056500_parquet") }}
)

select *
from source_data
qualify row_number() over (partition by transaction_hash order by block_timestamp desc) = 1
