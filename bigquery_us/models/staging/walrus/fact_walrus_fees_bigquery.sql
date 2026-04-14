{{ config(
    materialized = "incremental",
    unique_key = "date",
    tags = ["sui", "bitcoin-data"]
) }}

{% set max_epoch = get_max_timestamp(this, 'epoch') %}

WITH staking_data AS (
  SELECT
    DATE(TIMESTAMP_MILLIS(timestamp_ms)) AS date, 
    epoch,
    object_id, 
    version, 
    SAFE_CAST(JSON_EXTRACT_SCALAR(object_json, '$.rewards_pool') AS FLOAT64) AS rewards_pool
  FROM
    {{ source("SUI_BIGQUERY", "OBJECT") }}
  WHERE
    type_ = '0xfdc88f7d7cf30afab2f82e8380d11ee8f70efb90e863d1de8616fae1bb09ea77::staking_pool::StakingPool'
    {% if is_incremental() %}
        AND epoch > {{ max_epoch }}
    {% endif %}
), 

rewards_change AS (
  SELECT
    date,
    epoch, 
    object_id,
    version,
    rewards_pool,
    LAG(rewards_pool) OVER (
      PARTITION BY object_id, date
      ORDER BY version
    ) AS prev_rewards_pool,
    rewards_pool - LAG(rewards_pool) OVER (
      PARTITION BY object_id, date
      ORDER BY version
    ) AS rewards_pool_change
  FROM staking_data
)

SELECT 
  date,
  epoch,
  SUM(CASE WHEN rewards_pool_change > 0 THEN rewards_pool_change ELSE 0 END) AS fees, 
  SUM(CASE WHEN rewards_pool_change < 0 THEN -rewards_pool_change ELSE 0 END) AS revenue
FROM rewards_change
GROUP BY date, epoch
ORDER BY date