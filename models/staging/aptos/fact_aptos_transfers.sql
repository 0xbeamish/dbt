{{ config(
    materialized="incremental",
    snowflake_warehouse="APTOS_LG",
    unique_key=["transaction_hash", "event_index", "contract_address"],
    cluster_by=["block_timestamp", "contract_address", "transaction_hash"]
) }}

WITH 
token_meta AS (
  SELECT
      LOWER(token_address) AS token_address,
      COALESCE(decimals, 6) AS decimals,    
      symbol
  FROM {{ source('APTOS_FLIPSIDE', 'dim_tokens') }}
),

base AS (
  SELECT *
  FROM {{ ref('fact_aptos_token_transfers') }}
  {% if is_incremental() %}
    WHERE block_timestamp > (SELECT dateadd('day', -7, max(block_timestamp)) FROM {{ this }})
  {% endif %}
),

-- Create synthetic gas fee transfers with event_index = -1
gas_fee_transfers AS (
  SELECT
    tx.block_number,
    tx.block_timestamp,
    tx.tx_hash AS transaction_hash,
    tx.version AS transaction_index,  -- Aptos uses version as transaction position
    -1 AS event_index,  -- Use -1 to indicate fee transfers
    '0x1::aptos_coin::AptosCoin' AS contract_address,  -- APT native token address
    tx.sender AS from_address,
    '0x0000000000000000000000000000000000000000000000000000000000000000' AS to_address,  -- Fees are burned
    (tx.gas_used * tx.gas_unit_price) AS amount_raw,  -- Fee in raw units
    (tx.gas_used * tx.gas_unit_price) / POWER(10, 8) AS amount_native,  -- APT uses 8 decimals
    (tx.gas_used * tx.gas_unit_price) / POWER(10, 8) * COALESCE(p.price, 0) AS amount,
    COALESCE(p.price, 0) AS price,
    tx.gas_unit_price,
    tx.gas_used,
    tx.max_gas_amount
  FROM {{ source('APTOS_FLIPSIDE', 'fact_transactions') }} tx
  LEFT JOIN {{ source('APTOS_FLIPSIDE_PRICE', 'ez_hourly_token_prices') }} p
    ON DATE_TRUNC('hour', tx.block_timestamp) = p.hour
    AND LOWER(p.token_address) = '0xa'
  WHERE tx.tx_type = 'user_transaction'
    AND tx.success = 'true'
    AND tx.gas_used > 0
    AND tx.gas_unit_price > 0
    {% if is_incremental() %}
      AND tx.block_timestamp > (SELECT dateadd('day', -7, max(block_timestamp)) FROM {{ this }})
    {% endif %}
),

-- Combine token transfers with fee transfers
all_transfers AS (
  SELECT
    b.block_number,
    b.block_timestamp,
    b.transaction_hash,
    tx.version AS transaction_index,  -- Get Aptos transaction position from version
    b.event_index,
    b.contract_address,
    b.from_address,
    b.to_address,
    b.amount_raw,
    b.amount_native,
    b.amount,
    b.price,
    tx.gas_unit_price,
    tx.gas_used,
    tx.max_gas_amount
  FROM base b
  LEFT JOIN {{ source('APTOS_FLIPSIDE', 'fact_transactions') }} tx
    ON b.transaction_hash = tx.TX_HASH

  UNION ALL

  SELECT
    g.block_number,
    g.block_timestamp,
    g.transaction_hash,
    g.transaction_index,
    g.event_index,
    g.contract_address,
    g.from_address,
    g.to_address,
    g.amount_raw,
    g.amount_native,
    g.amount,
    g.price,
    g.gas_unit_price,
    g.gas_used,
    g.max_gas_amount
  FROM gas_fee_transfers g
)

SELECT
    block_timestamp,
    block_number,
    transaction_hash,
    transaction_index,
    event_index,
    contract_address,
    from_address,
    to_address,
    amount_raw,
    amount_native,
    amount,
    price
FROM all_transfers

