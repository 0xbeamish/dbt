{% set lookback_days = get_lookback_days() %}

{# Goldsky populates trace_id across all chains except Linea (format: call_{tx_hash}_{trace_path}).
   Verified 2026-02-19: 7/7 Goldsky chains have trace_id populated; only Linea is phantom. #}
{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["trace_id"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_timestamp')],
    merge_exclude_columns=["trace_id", "ingested_at"],
    snowflake_warehouse='NEXTGEN_WORLDCHAIN_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_WORLDCHAIN_MEDIUM', 'NEXTGEN_WORLDCHAIN_3XL')],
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
        parquet_raw:block_number::number(38,0) as block_number,
        parquet_raw:block_timestamp::timestamp_ntz as block_timestamp,
        parquet_raw:block_hash::varchar(16777216) as block_hash,
        parquet_raw:transaction_hash::varchar(16777216) as transaction_hash,
        parquet_raw:transaction_index::number(38,0) as transaction_index,
        parquet_raw:from_address::varchar(16777216) as from_address,
        parquet_raw:to_address::varchar(16777216) as to_address,
        parquet_raw:value::varchar(16777216) as value,  -- Keep as string in RAW
        parquet_raw:input::varchar(16777216) as input,
        parquet_raw:output::varchar(16777216) as output,
        parquet_raw:trace_type::varchar(16777216) as trace_type,
        parquet_raw:call_type::varchar(16777216) as call_type,
        parquet_raw:gas::varchar(16777216) as gas,  -- Keep as string in RAW
        parquet_raw:gas_used::varchar(16777216) as gas_used,  -- Keep as string in RAW
        parquet_raw:subtraces::varchar(16777216) as subtraces,
        parquet_raw:trace_address::varchar(16777216) as trace_address,
        parquet_raw:error::varchar(16777216) as error,
        parquet_raw:status::number(38,0) as status,
        parquet_raw:trace_id::varchar(16777216) as trace_id,
        parquet_raw:id::varchar(16777216) as id,  -- Goldsky internal ID
        -- Snowpipe metadata (not in parquet_raw, top-level landing table columns)
        filename as filename_snowpipe,
        _load_timestamp_utc as load_timestamp_utc_snowpipe,
        -- Audit timestamps (matches Bronze/Silver/Gold pattern)
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("PROD_LANDING", "raw_worldchain_traces_parquet") }}
)
select *
from source_data
where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
qualify row_number() over (partition by trace_id order by block_timestamp desc) = 1
