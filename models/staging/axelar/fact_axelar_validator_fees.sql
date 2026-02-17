{{
    config(
        materialized="table",
        snowflake_warehouse="AXELAR",
        enabled=false,
    )
}}

with prices as(
  SELECT date(hour) as date, avg(price) as price
  FROM {{source('ETHEREUM_FLIPSIDE_PRICE', 'ez_prices_hourly')}}
  WHERE name = 'Axelar'
  GROUP BY 1
)
SELECT
  DATE_TRUNC('DAY', block_timestamp) as date,
  SUM(fee / 1e6) as validator_fees_native,
  COALESCE(SUM(fee / 1e6 * p.price),0) as validator_fees,
FROM {{ source('AXELAR_FLIPSIDE_OSS', 'fact_transactions') }}  t
left join prices p on p.date = DATE_TRUNC('DAY', t.block_timestamp)
GROUP BY 1
ORDER BY 1 DESC
