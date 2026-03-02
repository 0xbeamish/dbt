{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["number"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_timestamp')],
    merge_exclude_columns=["number", "ingested_at"],
    snowflake_warehouse='NEXTGEN_CODEX_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_CODEX_SMALL', 'NEXTGEN_CODEX_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="RAW",
    schema="CODEX",
    group="codex"
) }}

-- RAW layer: Incremental table over Goldsky parquet source with explicit type enforcement
-- RAW layer rules:
-- - No renames: Keep original field names from source
-- - Type casting only: Extract from parquet_raw JSON and cast to appropriate types
-- - Preserve nulls: Don't coalesce to 0 or default values (that's Bronze layer responsibility)


with source_data as (
    select
        -- NOTE: Codex parquet uses 'number' and 'hash' (not 'block_number', 'block_hash')
        -- Renames happen in Bronze layer per RAW conventions
        parquet_raw:number::number(38,0) as number,
        parquet_raw:hash::varchar(16777216) as hash,
        parquet_raw:block_timestamp::timestamp_ntz as block_timestamp,
        parquet_raw:parent_hash::varchar(16777216) as parent_hash,
        parquet_raw:nonce::varchar(16777216) as nonce,
        parquet_raw:miner::varchar(16777216) as miner,
        parquet_raw:difficulty::varchar(16777216) as difficulty,
        parquet_raw:total_difficulty::varchar(16777216) as total_difficulty,
        parquet_raw:extra_data::varchar(16777216) as extra_data,
        parquet_raw:size::varchar(16777216) as size,
        parquet_raw:gas_limit::varchar(16777216) as gas_limit,
        parquet_raw:gas_used::varchar(16777216) as gas_used,
        parquet_raw:base_fee_per_gas::varchar(16777216) as base_fee_per_gas,
        parquet_raw:state_root::varchar(16777216) as state_root,
        parquet_raw:transactions_root::varchar(16777216) as transactions_root,
        -- NOTE: receipts_root not present in Codex Goldsky parquet (verified via OBJECT_KEYS)
        parquet_raw:sha3_uncles::varchar(16777216) as sha3_uncles,
        parquet_raw:withdrawals_root::varchar(16777216) as withdrawals_root,
        parquet_raw:logs_bloom::varchar(16777216) as logs_bloom,
        parquet_raw:transaction_count::number(38,0) as transaction_count,
        parquet_raw:id::varchar(16777216) as id,
        -- Audit timestamps
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("PROD_LANDING", "raw_codex_blocks_parquet") }}
)
select *
from source_data
where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}
qualify row_number() over (partition by number order by block_timestamp desc) = 1
