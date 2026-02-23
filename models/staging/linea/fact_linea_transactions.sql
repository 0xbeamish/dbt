{{ config(materialized="table") }}
with
    linea_transactions as (
        select
            parquet_raw:block_hash::string block_hash,
            parquet_raw:block_number block_number,
            parquet_raw:block_timestamp::int block_timestamp,
            parquet_raw:from_address::string from_address,
            parquet_raw:gas::decimal gas,
            parquet_raw:gas_price::decimal gas_price,
            parquet_raw:id::string id,
            parquet_raw:input::string input,
            parquet_raw:to_address::string to_address,
            parquet_raw:transaction_hash::string hash,
            parquet_raw:value::string value,
            parquet_raw:receipt_gas_used::decimal gas_used,
            parquet_raw:receipt_effective_gas_price::decimal effective_gas_price,
            parquet_raw:receipt_status::int receipt_status
        from {{ source("PROD_LANDING", "raw_linea_transactions_parquet") }}
        qualify row_number() over (partition by hash order by block_timestamp desc) = 1
    )
select *
from linea_transactions
