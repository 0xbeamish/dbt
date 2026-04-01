{{
    config(
        materialized='table',
        snowflake_warehouse='ASTER',
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
 }}

with date_spine as (
  select date_spine.date
  from {{ ref('dim_date_spine') }} date_spine
  where date_spine.date between '2025-09-17' and (to_date(sysdate()) - 1)
),

aster_metrics as (
  select
    date,
    base_asset,
    volume
  from {{ ref('fact_aster_metrics') }}
),

asset_category as (
  select * from (
    values
      ('EUR','forex'),
      ('JPY','forex'),
      ('AUD','forex'),
      ('GBP','forex'),
      ('CHF','forex'),
      ('MXN','forex'),

      ('PAXG','commodities'),

      ('AAPL','stock'),
      ('AMZN','stock'),
      ('MSFT','stock'),
      ('GOOG','stock'),
      ('NVDA','stock'),
      ('TSLA','stock'),
      ('QQQ','stock'),
      ('META','stock')
  ) as t(base_asset, category)
)

select
  d.date,
  coalesce(c.category, 'crypto') as category,
  sum(m.volume) as volume
from date_spine d
left join aster_metrics m
  on m.date = d.date
left join asset_category c
  on upper(m.base_asset) = c.base_asset
group by d.date, coalesce(c.category, 'crypto')
order by d.date, category
