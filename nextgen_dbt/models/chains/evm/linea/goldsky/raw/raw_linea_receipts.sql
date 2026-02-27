{{ config(
    alias="fact_receipts",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_LINEA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_LINEA_SMALL', 'NEXTGEN_LINEA_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="RAW",
    schema="LINEA",
    group="linea"
) }}

-- RAW layer: Incremental table over Goldsky receipts parquet source
-- Linea receipt data is delivered separately from transactions (Goldsky pipeline split)
-- Contains: gas_used, effective_gas_price, contract_address per transaction
--
-- NOTE: No block_timestamp in receipts parquet — incremental uses NOT IN filter
-- Receipt data is immutable; once loaded, rows don't change
--
-- RAW layer rules:
-- - No renames: Keep original field names from source
-- - Type casting only: Extract from parquet_raw JSON and cast to appropriate types
-- - Preserve nulls: Don't coalesce to 0 or default values

with source_data as (
    select
        parquet_raw:transaction_hash::varchar(16777216) as transaction_hash,
        parquet_raw:gas_used::varchar(16777216) as gas_used,
        parquet_raw:effective_gas_price::varchar(16777216) as effective_gas_price,
        parquet_raw:contract_address::varchar(16777216) as contract_address,
        parquet_raw:id::varchar(16777216) as id,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("PROD_LANDING", "raw_linea_receipts_parquet") }}
)
select *
from source_data
{% if is_incremental() %}
where transaction_hash not in (select transaction_hash from {{ this }})
{% endif %}
qualify row_number() over (partition by transaction_hash order by id desc) = 1
