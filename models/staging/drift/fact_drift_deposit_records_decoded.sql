{{
    config(
        materialized="incremental",
        snowflake_warehouse="SNOWPARK_WAREHOUSE_S",
        alias="fact_drift_deposit_records_decoded",
        unique_key=['tx_id', 'index'],
        cluster_by=['block_date'],
        incremental_strategy='merge',
        incremental_predicates = [
            "DBT_INTERNAL_DEST.block_date >= dateadd(day, -5, sysdate())"
        ]
    )
}}
WITH base AS (
    SELECT
        *
    FROM {{ ref('fact_drift_deposit_records_encoded') }}
    WHERE
        1=1
        AND block_date >= DATE('2025-07-01')
        {% if is_incremental() %}
            AND block_date >= (select dateadd('day', -2, max(block_date)) from {{ this }})
        {% endif %}
), drift_idl AS (
  SELECT
    PARSE_JSON(idls.parquet_raw::STRING) AS idl
  FROM {{ source("SNOWPIPE_DB", "FACT_ARTEMIS_ABIS") }} idls
  WHERE contract_address = 'dRiftyHA39MWEi3m9aunc5MzRF1JYuBsbn6VPcn33UH_fix_duplicate_padding'
  order by _LOAD_TIMESTAMP_UTC desc
  LIMIT 1
)
SELECT
    *,
    PARSE_JSON(DECODE_SOLANA_INNER_INSTRUCTION_BATCH_V2(drift_idl.idl::STRING, encoded_data)) AS decoded_data
FROM base, drift_idl
