
{{
    config(
        materialized="incremental",
        snowflake_warehouse="SNOWPARK_WAREHOUSE",
        alias="fact_pumpfun_trades_decoded",
        incremental_strategy="merge",
        unique_key=['ez_swaps_id'],
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        full_refresh=var("full_refresh", false),
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with encoded_data as (
    select * 
    from {{ ref('fact_pumpfun_trades_encoded') }}
    where (program_id = '6EF8rrecthR5Dkzon8Nwu78hRvfCKubJ14M5uBEwF6P')
    AND (
        (substr(encoded_data, 0, 9) IN ('2zjR1PvPv', '2w2Yw47Qf'))
        OR
        (substr(encoded_data, 0, 9) IN ('5jRcjdixR', 'AJTQ2h9DX', '5eVwnpSsk', '244PPAPdR', 'PSwAUEdYw', 'i43WeUBGK', '6CKGW8fUn')
         AND block_timestamp::date > '2026-02-11')
        OR
        (substr(encoded_data, 0, 9) IN ('3XtPyZTcg', 'aHBC172jt', 'DEbhLzAqA')
         AND block_timestamp::date > '2026-04-28')
    )
    {% if is_incremental() %}
    and block_timestamp::date > (select dateadd(day, -3, max(block_timestamp::date)) from {{ this }})
    {% endif %}
)
, pump_idl AS (
  SELECT 
    PARSE_JSON(idls.parquet_raw::STRING) AS idl
  FROM {{ source('SNOWPIPE_DB', 'FACT_ARTEMIS_ABIS') }} idls
  WHERE contract_address = '6EF8rrecthR5Dkzon8Nwu78hRvfCKubJ14M5uBEwF6P'
  limit 1
)
, pump_idl_v2 AS (
  SELECT 
    PARSE_JSON(idls.parquet_raw::STRING) AS idl
  FROM {{ source('SNOWPIPE_DB', 'FACT_ARTEMIS_ABIS') }} idls
  WHERE contract_address = '6EF8rrecthR5Dkzon8Nwu78hRvfCKubJ14M5uBEwF6P_v2'
  limit 1
)
, pump_idl_v3 AS (
  SELECT
    PARSE_JSON(
      REPLACE(idls.parquet_raw::STRING, '"fields":["bool"]', '"fields":[{"name":"value","type":"bool"}]')
    ) AS idl
  FROM {{ source('SNOWPIPE_DB', 'FACT_ARTEMIS_ABIS') }} idls
  WHERE contract_address = '6EF8rrecthR5Dkzon8Nwu78hRvfCKubJ14M5uBEwF6P_v3'
  limit 1
)
, decoded_data AS (
  SELECT
    encoded_data.*,
    PARSE_JSON(DECODE_SOLANA_INNER_INSTRUCTION_BATCH_V2(pump_idl.idl::STRING, encoded_data)) AS decoded_data
  FROM encoded_data, pump_idl
  where encoded_data.block_id < 373986961
)
, decoded_data_v2 AS (
  SELECT
    encoded_data.*,
    PARSE_JSON(DECODE_SOLANA_INNER_INSTRUCTION_BATCH_V2(pump_idl_v2.idl::STRING, encoded_data)) AS decoded_data
  FROM encoded_data, pump_idl_v2
  WHERE encoded_data.block_id >= 373986961
    AND substr(encoded_data, 0, 9) IN ('2zjR1PvPv', '2w2Yw47Qf')
)
, decoded_data_v3 AS (
  SELECT
    encoded_data.*,
    PARSE_JSON(DECODE_SOLANA_INNER_INSTRUCTION_BATCH_V2(pump_idl_v3.idl::STRING, encoded_data)) AS decoded_data
  FROM encoded_data, pump_idl_v3
  WHERE encoded_data.block_id >= 399428267
    AND substr(encoded_data, 0, 9) IN ('5jRcjdixR', 'AJTQ2h9DX', '5eVwnpSsk', '244PPAPdR', 'PSwAUEdYw', 'i43WeUBGK', '6CKGW8fUn')
)
, decoded_data_v4 AS (
  SELECT
    encoded_data.*,
    PARSE_JSON(DECODE_SOLANA_INNER_INSTRUCTION_BATCH_V2(pump_idl_v3.idl::STRING, encoded_data)) AS decoded_data
  FROM encoded_data, pump_idl_v3
  WHERE encoded_data.block_id >= 416106631
    AND substr(encoded_data, 0, 9) IN ('3XtPyZTcg', 'aHBC172jt', 'DEbhLzAqA')
)
, decoded_data_combined AS (
  SELECT * FROM decoded_data
  UNION ALL
  SELECT * FROM decoded_data_v2
  UNION ALL
  SELECT * FROM decoded_data_v3
  UNION ALL
  SELECT * FROM decoded_data_v4
)
, decoded_extract as (
    SELECT 
      decoded_data_combined.*,
      decoded_data:fee::NUMBER / 1e9 AS fee_native,
      fee_native * price as fee,
      decoded_data:fee_basis_points::NUMBER AS fee_basis_points,
      decoded_data:fee_recipient::STRING AS fee_recipient,
      decoded_data:creator_fee::NUMBER / 1e9 AS creator_fee_native,
      creator_fee_native * price as creator_fee,
      decoded_data:creator_fee_basis_points::NUMBER AS creator_fee_basis_points,
      decoded_data:creator::STRING AS creator
    FROM decoded_data_combined
    left join {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly') }} p
        on p.hour = date_trunc('hour', block_timestamp) and p.token_address = 'So11111111111111111111111111111111111111112'
)
select
  swap_program,
  block_id,
  block_timestamp,
  tx_id,
  program_id,
  swapper,
  swap_from_mint,
  swap_from_symbol,
  swap_from_amount,
  swap_from_amount_usd,
  swap_to_mint,
  swap_to_symbol,
  swap_to_amount,
  swap_to_amount_usd,
  _log_id,
  inserted_timestamp,
  modified_timestamp,
  ez_swaps_id,
  encoded_data,
  decoded_data,
  fee_native,
  fee,
  fee_basis_points,
  fee_recipient,
  creator_fee_native,
  creator_fee,
  creator_fee_basis_points,
  creator
from decoded_extract