{{ config(
    alias="fact_backfill_events",
    materialized="view",
    snowflake_warehouse='NEXTGEN_HYPEREVM_SMALL',
    database="RAW",
    schema="HYPEREVM",
    group="hyperevm"
) }}

-- RAW layer: Backfill events for HyperEVM (historical gap-fill from Goldsky)
-- Same schema as raw_hyperevm_events for seamless UNION in Silver
-- Backfill data is static - use view materialization
-- Only included on full refresh in Silver layer


select
    parquet_raw:block_hash::varchar(16777216) as block_hash,
    parquet_raw:block_number::number(38,0) as block_number,
    parquet_raw:block_timestamp::timestamp_ntz as block_timestamp,
    parquet_raw:contract_address::varchar(16777216) as contract_address,
    parquet_raw:data::varchar(16777216) as data,
    parquet_raw:id::varchar(16777216) as id,
    parquet_raw:log_index::number(38,0) as log_index,
    parquet_raw:topics::varchar(16777216) as topics,
    parquet_raw:transaction_hash::varchar(16777216) as transaction_hash,
    parquet_raw:transaction_index::number(38,0) as transaction_index,
    -- Audit timestamps (matches Bronze/Silver/Gold pattern)
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("PROD_LANDING", "raw_hyperevm_backfill_logs_parquet") }}
-- Defensive deduplication: ensure unique (transaction_hash, log_index) even if source has duplicates
-- Backfill parquet files may be loaded multiple times or contain overlapping data from multiple exports
qualify row_number() over (partition by transaction_hash, log_index order by block_timestamp desc) = 1
