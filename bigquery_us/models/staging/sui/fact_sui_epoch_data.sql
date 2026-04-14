{{ config(materialized="incremental", tags=["sui", "bitcoin-data"], unique_key=["date", "epoch"]) }}

{% set max_date = get_max_timestamp(this, 'date') %}
{% set max_epoch = get_max_timestamp(this, 'epoch') %}
WITH
  extracted_data AS (
    SELECT
      DATE(TIMESTAMP_MILLIS(CAST(timestamp_ms AS INT64))) AS date,
      JSON_EXTRACT_SCALAR(event_json, '$.epoch') AS epoch,
      JSON_EXTRACT_SCALAR(event_json, '$.leftover_storage_fund_inflow') AS leftover_storage_fund_inflow,
      JSON_EXTRACT_SCALAR(event_json, '$.protocol_version') AS protocol_version,
      JSON_EXTRACT_SCALAR(event_json, '$.reference_gas_price') AS reference_gas_price,
      CAST(JSON_EXTRACT_SCALAR(event_json, '$.stake_subsidy_amount') AS NUMERIC) / 1e9 AS stake_subsidy_amount,
      JSON_EXTRACT_SCALAR(event_json, '$.storage_charge') AS storage_charge,
      JSON_EXTRACT_SCALAR(event_json, '$.storage_fund_balance') AS storage_fund_balance,
      JSON_EXTRACT_SCALAR(event_json, '$.storage_fund_reinvestment') AS storage_fund_reinvestment,
      JSON_EXTRACT_SCALAR(event_json, '$.storage_rebate') AS storage_rebate,
      JSON_EXTRACT_SCALAR(event_json, '$.total_gas_fees') AS total_gas_fees,
      JSON_EXTRACT_SCALAR(event_json, '$.total_stake') AS total_stake,
      JSON_EXTRACT_SCALAR(event_json, '$.total_stake_rewards_distributed') AS total_stake_rewards_distributed
    FROM `bigquery-public-data.crypto_sui_mainnet_us.EVENT`
    WHERE
        event_type LIKE '%SystemEpochInfoEvent%'
        {% if is_incremental() %}
            AND DATE(TIMESTAMP_MILLIS(CAST(timestamp_ms AS INT64))) > '{{ max_date }}'
            AND epoch > {{ max_epoch }}
        {% endif %}
  )
SELECT * FROM extracted_data
QUALIFY ROW_NUMBER() OVER (PARTITION BY date ORDER BY stake_subsidy_amount DESC) = 1
