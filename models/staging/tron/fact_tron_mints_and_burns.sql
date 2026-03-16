
{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key="date",
        snowflake_warehouse="TRON_LG",
    )
}}

with block_rewards_classified AS (
  SELECT
      b.datetime as timestamp,
      b.block_number as number,
      CASE 
        WHEN b.block_number < 14228706 THEN 32
        WHEN b.block_number < 59200000 THEN 16
        ELSE 8
      END AS block_rewards,
      CASE 
        WHEN b.block_number < 14228706 THEN 16
        WHEN b.block_number < 59200000 THEN 160
        ELSE 128
      END AS voting_rewards
  FROM {{ source('TRON_SONARX', 'blocks') }} b
  {% if is_incremental() %}
      where b.datetime::date >= (select dateadd('day', -3, max(date)) from {{ this }})
  {% endif %}
)
, block_issuance AS (
  SELECT *,
    block_rewards + voting_rewards AS rewards_this_block
  FROM block_rewards_classified
)
, daily_burned AS (
  SELECT
      DATE_TRUNC('day', datetime) AS date,
      SUM(trx_burned) AS burned_trx
  FROM {{ source('TRON_SONARX', 'blocks') }}
  {% if is_incremental() %}
      where datetime::date >= (select dateadd('day', -3, max(date)) from {{ this }})
  {% endif %}
  GROUP BY 1
)
, daily_rewards as (
    select
        timestamp::date as date,
        sum(rewards_this_block) as trx_created
    from block_issuance
    group by date
)
select
    r.date,
    trx_created,
    burned_trx as trx_burned
from daily_rewards r
left join daily_burned using(date)
{% if is_incremental() %}
    where r.date >= (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}
