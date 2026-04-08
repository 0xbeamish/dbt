
{{
    config(
        materialized='incremental',
        snowflake_warehouse='SNOWPARK_WAREHOUSE',
        full_refresh=false,
        incremental_strategy='microbatch',
        event_time='block_timestamp',
        begin='2025-08-10',
        batch_size='day',
        concurrent_batches=true,
    )
 }}

with swaps as (
    SELECT
        *
    FROM {{ ref('fact_meteora_encoded_dbc_swaps') }}
    WHERE 1=1
    {% if is_incremental() %}
        and block_timestamp > (select MAX(block_timestamp) from {{ this }})
    {% else %}
        and block_timestamp >= '2025-04-23'
    {% endif %}
)
, meteora_dbc_idl AS (
  SELECT
    PARSE_JSON(idls.parquet_raw::STRING) AS idl
  FROM {{ source('SNOWPIPE_DB', 'FACT_ARTEMIS_ABIS') }} idls
  WHERE contract_address = 'dbcij3LWUppWqq96dh6gJWwBifmcGfLSB5D4DuSMaqN_v5'
  limit 1
)
SELECT
    swaps.*
    , PARSE_JSON(pc_dbt_db.prod.DECODE_SOLANA_INNER_INSTRUCTION_BATCH_V2(idl::STRING, encoded_data)) as decoded_data
FROM swaps, meteora_dbc_idl
