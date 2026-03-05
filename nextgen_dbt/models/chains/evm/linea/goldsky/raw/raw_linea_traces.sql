{% set lookback_days = get_lookback_days() %}

{# Linea is the only Goldsky chain where trace_id is phantom (verified 2026-02-19: 0/50M non-null).
   All other Goldsky chains (Ink, Worldchain, Celo, Unichain, Plasma, HyperEVM) have it populated. #}
{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["id"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_timestamp')],
    merge_exclude_columns=["id", "ingested_at"],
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


-- Column order matches Goldsky parquet structure
-- Extract from parquet_raw JSON column and cast to appropriate types
-- Note: Type casting is for type safety, NOT data transformation (no LOWER(), no value conversions, etc.)
--
-- PERFORMANCE OPTIMIZATION: Extract all fields once in CTE, then filter on extracted timestamp
-- This avoids redundant JSON extraction and allows use of build_date_cte_filter macro
with source_data as (
    select
        parquet_raw:block_number::number(38,0) as block_number,
        -- Linea uses Unix timestamp, convert to timestamp_ntz
        to_timestamp(parquet_raw:block_timestamp::number)::timestamp_ntz as block_timestamp,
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
        -- REMOVED: reward_type is a phantom column (not in Linea parquet, confirmed via LATERAL FLATTEN)
        -- parquet_raw:reward_type silently returns NULL from VARIANT extraction
        parquet_raw:gas::varchar(16777216) as gas,  -- Keep as string in RAW
        parquet_raw:gas_used::varchar(16777216) as gas_used,  -- Keep as string in RAW
        parquet_raw:subtraces::varchar(16777216) as subtraces,
        parquet_raw:trace_address::varchar(16777216) as trace_address,
        -- REMOVED: error is a phantom column (not in Linea parquet, confirmed via LATERAL FLATTEN)
        -- parquet_raw:error silently returns NULL from VARIANT extraction
        parquet_raw:status::number(38,0) as status,
        -- trace_id is phantom for Linea (verified 2026-02-19: 0/50M non-null). All other Goldsky chains have it.
        -- Using Goldsky's `id` field as unique key instead.
        parquet_raw:id::varchar(16777216) as id,  -- Goldsky internal ID
        -- Audit timestamps (matches Bronze/Silver/Gold pattern)
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("PROD_LANDING", "raw_linea_traces_parquet") }}
)
select *
from source_data
-- Defensive: Goldsky sent 767K stub trace records for Linea (blocks 23.4M-23.6M, Sept 18-21 2025)
-- containing only id + transaction_hash with all other fields NULL. Each stub had a matching
-- complete record with the same id. This was observed for Linea only (no other Goldsky chain affected).
-- Filter ensures stubs don't enter the pipeline, especially on --full-refresh where the date
-- filter becomes 1=1 and can't implicitly exclude NULLs.
where block_timestamp is not null
    and {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
-- trace_id is phantom for Linea (still NULL as of 2026-02-19). Using `id` for dedup.
qualify row_number() over (partition by id order by block_timestamp desc) = 1
