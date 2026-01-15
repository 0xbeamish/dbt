{% set lookback_days = var('lookback_days', 3) %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "log_index"],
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
        parquet_raw:block_hash::varchar(16777216) as block_hash,
        parquet_raw:block_number::number(38,0) as block_number,
        parquet_raw:block_timestamp::timestamp_ntz as block_timestamp,
        parquet_raw:contract_address::varchar(16777216) as contract_address,
        parquet_raw:data::varchar(16777216) as data,
        parquet_raw:id::varchar(16777216) as id,  -- Goldsky internal ID
        parquet_raw:log_index::number(38,0) as log_index,
        parquet_raw:topics::varchar(16777216) as topics,  -- Comma-separated list of topic hashes
        parquet_raw:transaction_hash::varchar(16777216) as transaction_hash,
        parquet_raw:transaction_index::number(38,0) as transaction_index
    from {{ source("PROD_LANDING", "raw_abstract_logs_parquet") }}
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
qualify row_number() over (partition by transaction_hash, log_index order by block_timestamp desc) = 1

