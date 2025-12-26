{{ config(
    materialized="incremental", 
    snowflake_warehouse="TEMPO_ANDANTINO", 
    unique_key=["transaction_hash", "log_index"]
) }}

WITH
    tip20_transfers AS (
        SELECT
            parquet_raw:block_timestamp::timestamp_ntz AS block_timestamp
            , parquet_raw:block_hash::string AS block_hash
            , parquet_raw:block_number::number AS block_number
            , parquet_raw:id::string AS id
            , parquet_raw:log_index::number AS log_index
            , parquet_raw:transaction_hash::string AS transaction_hash
            , parquet_raw:transaction_index::number AS transaction_index
            , parquet_raw:sender::string AS from_address
            , parquet_raw:recipient::string AS to_address
            , parquet_raw:amount::number AS amount
        from {{ source("PROD_LANDING", "raw_tempo_andantino_tip20_transfers_parquet") }}
        {% if is_incremental() %}
            where parquet_raw:block_timestamp::timestamp_ntz >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}
    )
SELECT
    tt.block_timestamp
    , tt.transaction_index
    , tt.transaction_hash
    , tt.log_index
    , tt.from_address
    , tt.to_address
    , tat.contract_address
    , nt.symbol
    , nt.currency
    , tat.amount_raw AS amount_raw
    , tat.amount_raw / 1e6 AS amount_native
    , tat.amount_raw / 1e6 AS amount
FROM tip20_transfers tt
JOIN pc_dbt_db.prod.fact_tempo_andantino_transfers tat 
    ON tt.transaction_hash = tat.transaction_hash AND tt.from_address = tat.from_address AND tt.to_address = tat.to_address
JOIN pc_dbt_db.prod.fact_tempo_new_tokens nt
    ON tat.contract_address = nt.token
