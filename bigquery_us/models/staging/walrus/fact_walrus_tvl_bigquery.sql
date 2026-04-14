{{ config(
    materialized = "incremental",
    unique_key = "date",
    tags = ["sui", "bitcoin-data"]
) }}

{% set max_epoch = get_max_timestamp(this, 'epoch') %}

WITH partitioned_balances AS (
  SELECT
    DATE(TIMESTAMP_MILLIS(timestamp_ms)) AS date, 
    epoch,
    object_id,
    version,  
    JSON_EXTRACT_SCALAR(object_json, '$.wal_balance') AS wal_balance,  
    ROW_NUMBER() OVER (PARTITION BY object_id,  DATE(TIMESTAMP_MILLIS(timestamp_ms)) ORDER BY version DESC) AS version_rank
  FROM {{ source("SUI_BIGQUERY", "OBJECT") }}
  WHERE
    type_ = '0xfdc88f7d7cf30afab2f82e8380d11ee8f70efb90e863d1de8616fae1bb09ea77::staking_pool::StakingPool'
    {% if is_incremental() %}
        AND epoch > {{ max_epoch }}
    {% endif %}
)

SELECT
  date, 
  epoch,
  SUM(CAST(wal_balance AS FLOAT64)) AS tvl
FROM partitioned_balances
WHERE version_rank = 1
GROUP BY date, epoch
ORDER BY date DESC
