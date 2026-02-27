{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_tip20_transfers",
    materialized="incremental",
    unique_key=["transaction_hash", "log_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_timestamp')],
    merge_exclude_columns=["transaction_hash", "log_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TEMPO_SMALL', 'NEXTGEN_TEMPO_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="RAW",
    schema="TEMPO",
    group="tempo"
) }}

-- RAW layer: Incremental table over Goldsky parquet source for TIP-20 token transfers
-- TIP-20 is Tempo's enshrined stablecoin token standard optimized for payments
-- Explicitly list columns to prevent schema drift and force errors on upstream changes
-- Incremental: Uses get_lookback_days() for consistent date filtering
-- Dev runs: Use --vars '{"test_mode": true}' for 1-day window + small warehouse
-- Custom: Use --vars '{"lookback_days": 7}' to override window size
--
-- RAW layer rules:
-- - No renames: Keep original field names from source
-- - Type casting only: Extract from parquet_raw JSON and cast to appropriate types
-- - Preserve nulls: Don't coalesce to 0 or default values (that's Bronze layer responsibility)


-- Column order matches Goldsky parquet structure for TIP-20 transfers
-- Extract from parquet_raw JSON column and cast to appropriate types
-- Note: Type casting is for type safety, NOT data transformation (no LOWER(), no value conversions, etc.)
--
-- PERFORMANCE OPTIMIZATION: Extract all fields once in CTE, then filter on extracted timestamp
-- This avoids redundant JSON extraction and allows use of date_based_incremental_filter macro
with source_data as (
    select
        parquet_raw:amount::varchar(16777216) as amount,  -- Keep as string in RAW (may be large numbers)
        parquet_raw:block_hash::varchar(16777216) as block_hash,
        parquet_raw:block_number::number(38,0) as block_number,
        parquet_raw:block_timestamp::timestamp_ntz as block_timestamp,
        parquet_raw:contract_address::varchar(16777216) as contract_address,
        parquet_raw:id::varchar(16777216) as id,  -- Goldsky internal ID
        parquet_raw:log_index::number(38,0) as log_index,
        parquet_raw:recipient::varchar(16777216) as recipient,
        parquet_raw:sender::varchar(16777216) as sender,
        parquet_raw:transaction_hash::varchar(16777216) as transaction_hash,
        parquet_raw:transaction_index::number(38,0) as transaction_index,
        -- Audit timestamps (matches Bronze/Silver/Gold pattern)
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("PROD_LANDING", "raw_tempo_tip20_transfers_parquet") }}
)
select *
from source_data
where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
qualify row_number() over (partition by transaction_hash, log_index order by block_timestamp desc) = 1
