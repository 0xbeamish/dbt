{{ config(materialized="table", snowflake_warehouse="GEODNET") }}
with burns as (
  select
    trunc(block_timestamp, 'day') date,
    amount_usd
  from
    {{ source('POLYGON_FLIPSIDE', 'ez_token_transfers') }}
  where
    lower(contract_address) = lower('0xAC0F66379A6d7801D7726d5a943356A172549Adb')
    and lower(to_address) = lower('0x000000000000000000000000000000000000dead')
)
, daily_burns as (
  select
    date,
    sum(amount_usd) as revenue,
    sum(amount_usd) / 0.8 as fees
  from
    burns
  GROUP by
    1
)
, date_spine as (
  select date
  from {{ ref("dim_date_spine") }}
  where date >= '2023-04-20'
    and date < to_date(sysdate())
)
select
  date_spine.date,
  coalesce(daily_burns.revenue, 0) as revenue,
  coalesce(daily_burns.fees, 0) as fees,
  'polygon' as chain,
  'geodnet' as protocol
from
  date_spine
left join daily_burns using (date)
ORDER by
  1 ASC