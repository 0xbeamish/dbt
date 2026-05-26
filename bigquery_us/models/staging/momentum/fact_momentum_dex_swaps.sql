{{ config(enabled=false, materialized="incremental", unique_key="unique_id", tags=["sui", "bitcoin-data"]) }}

{% set max_epoch = get_max_timestamp(this, 'epoch') %}

WITH extracted_swaps_raw AS (
  SELECT DISTINCT
    DATE(TIMESTAMP_MILLIS(timestamp_ms)) AS date,
    epoch,
    timestamp_ms,
    sender, 
    transaction_digest || '-' || TO_JSON_STRING(event_json) AS unique_id,
    JSON_EXTRACT_SCALAR(event_json, '$.pool_id') AS pool,
    CAST(JSON_EXTRACT_SCALAR(event_json, '$.amount_x') AS FLOAT64) AS amount_a_swapped_raw,
    CAST(JSON_EXTRACT_SCALAR(event_json, '$.amount_y') AS FLOAT64) AS amount_b_swapped_raw,
    CAST(JSON_EXTRACT_SCALAR(event_json, '$.fee_amount') AS FLOAT64) AS fee_amount_raw,
    CAST(JSON_EXTRACT_SCALAR(event_json, '$.protocol_fee') AS FLOAT64) AS protocol_fee_amount_raw,
    CAST(JSON_EXTRACT_SCALAR(event_json, '$.reserve_x') AS FLOAT64) AS vault_a_amount_raw,
    CAST(JSON_EXTRACT_SCALAR(event_json, '$.reserve_y') AS FLOAT64) AS vault_b_amount_raw,
    CAST(JSON_EXTRACT_SCALAR(event_json, '$.x_for_y') AS BOOL) AS a_to_b,
    transaction_digest
  FROM {{ source("SUI_BIGQUERY", "EVENT") }}
  WHERE event_type = '0x70285592c97965e811e0c6f98dccc3a9c2b4ad854b3594faab9597ada267b860::trade::SwapEvent'
    {% if is_incremental() %}
      AND epoch > {{ max_epoch }}
    {% endif %}
)

SELECT DISTINCT
  date,
  extracted_swaps_raw.epoch,
  extracted_swaps_raw.timestamp_ms,
  sender, 
  unique_id,
  pool,
  transaction_digest,
  a_to_b,
  
  CASE
    WHEN a_to_b THEN token_address_a
    ELSE token_address_b
  END AS fee_address, 
  fee_amount_raw,
  protocol_fee_amount_raw,
  
  token_address_a,
  amount_a_swapped_raw,
  vault_a_amount_raw,

  token_address_b,
  amount_b_swapped_raw,
  vault_b_amount_raw, 

FROM extracted_swaps_raw
LEFT JOIN {{ ref("dim_momentum_pools") }} AS momentum_pools
  ON extracted_swaps_raw.pool = momentum_pools.pool_address