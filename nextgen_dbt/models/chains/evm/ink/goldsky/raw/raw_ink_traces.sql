{% set lookback_days = get_lookback_days() %}

{# Goldsky populates trace_id across all chains (format: call_{tx_hash}_{trace_path}).
   Originally phantom for Ink (0 non-null rows), but Goldsky backfilled it (verified 2026-02-19: 528M/528M non-null).
   Linea is the only Goldsky chain where trace_id remains phantom. #}
{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["trace_id"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_timestamp')],
    merge_exclude_columns=["trace_id", "ingested_at"],
    snowflake_warehouse='NEXTGEN_INK_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_INK_SMALL', 'NEXTGEN_INK_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="RAW",
    schema="INK",
    group="ink"
) }}

-- RAW layer: Incremental table over Goldsky parquet source with explicit type enforcement
-- RAW layer rules:
-- - No renames: Keep original field names from source
-- - Type casting only: Extract from parquet_raw JSON and cast to appropriate types
-- - Preserve nulls: Don't coalesce to 0 or default values (that's Bronze layer responsibility)


with source_data as (
    select
        parquet_raw:block_number::number(38,0) as block_number,
        parquet_raw:block_timestamp::timestamp_ntz as block_timestamp,
        parquet_raw:block_hash::varchar(16777216) as block_hash,
        parquet_raw:transaction_hash::varchar(16777216) as transaction_hash,
        parquet_raw:transaction_index::number(38,0) as transaction_index,
        parquet_raw:from_address::varchar(16777216) as from_address,
        parquet_raw:to_address::varchar(16777216) as to_address,
        parquet_raw:value::varchar(16777216) as value,
        parquet_raw:input::varchar(16777216) as input,
        parquet_raw:output::varchar(16777216) as output,
        parquet_raw:trace_type::varchar(16777216) as trace_type,
        parquet_raw:call_type::varchar(16777216) as call_type,
        -- REMOVED: reward_type is a phantom column (not in Ink parquet, confirmed via LATERAL FLATTEN)
        -- parquet_raw:reward_type silently returns NULL from VARIANT extraction
        parquet_raw:gas::varchar(16777216) as gas,
        parquet_raw:gas_used::varchar(16777216) as gas_used,
        parquet_raw:subtraces::varchar(16777216) as subtraces,
        parquet_raw:trace_address::varchar(16777216) as trace_address,
        parquet_raw:error::varchar(16777216) as error,
        parquet_raw:status::number(38,0) as status,
        -- trace_id was originally phantom for Ink but Goldsky backfilled it (verified 2026-02-19).
        parquet_raw:trace_id::varchar(16777216) as trace_id,
        parquet_raw:id::varchar(16777216) as id,
        -- Audit timestamps
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("PROD_LANDING", "raw_ink_traces_parquet") }}
)
select *
from source_data
where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}
qualify row_number() over (partition by trace_id order by block_timestamp desc) = 1
