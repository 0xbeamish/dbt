{{
    config(
        materialized='table',
        snowflake_warehouse='LIGHTER',
        database='LIGHTER',
        schema='core',
        alias='ez_metrics_by_token',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with oi_data as (
  select 
    cast(date as date) as date,
    upper(symbol) as symbol,
    MAX(oi_notional_value) as oi_notional_value
  from {{ ref('fact_lighter_oi_data') }}
  where date >= '2025-09-08'
  group by 1, 2
),
lighter_stats as (
  select 
    cast(date as date) as date,
    upper(symbol) as symbol,
    trade_count,
    volume
  from {{ ref('fact_lighter_daily_stats') }}
),
volume_data as (
  select 
    cast(date as date) as date,
    upper(symbol) as symbol,
    perp_volume as volume
  from {{ ref('fact_lighter_volume') }}
),
funding_rates as (
  select 
    cast(date as date) as date,
    upper(symbol) as symbol,
    funding_rate
  from {{ ref('fact_lighter_funding_rates') }}
),
date_spine as (
  select date
  from {{ ref('dim_date_spine') }}
  where date between date '2025-01-17' and (to_date(sysdate()) - 1)
),
tokens as (
  select distinct symbol from oi_data
  union
  select distinct symbol from lighter_stats
  union
  select distinct symbol from volume_data
  union
  select distinct symbol from funding_rates
),
token_date_spine as (
  select d.date, t.symbol
  from date_spine d
  cross join tokens t
)
, pivoted_depth AS (
    SELECT *
    FROM (
        SELECT 
        DAY,
        DEPTH,
        BP
        FROM {{ ref('fact_lighter_depth') }}
    )
    PIVOT (
        MAX(DEPTH)
        FOR BP IN (1, 2, 3)
    )
)
, depth AS (
    SELECT 
        DAY as date,
        'BTC' as symbol,
        "1" as depth_1bps,
        "2" as depth_2bps,
        "3" as depth_3bps
    FROM pivoted_depth
)

select
  tds.date,
  tds.symbol as token,
  MAX(o.oi_notional_value) * 2 as open_interest,
  MAX(s.trade_count) as perp_txns,
  MAX(v.volume) as perp_volume,
  MAX(f.funding_rate) as funding_rate,
  SUM(d.depth_1bps) as depth_1bps,
  SUM(d.depth_2bps) as depth_2bps,
  SUM(d.depth_3bps) as depth_3bps
from token_date_spine tds
left join oi_data o
  on o.date = tds.date and o.symbol = tds.symbol
left join lighter_stats s
  on s.date = tds.date and s.symbol = tds.symbol
left join funding_rates f
  on f.date = tds.date and f.symbol = tds.symbol
left join volume_data v
  on v.date = tds.date and v.symbol = tds.symbol
left join depth d
  on d.date = tds.date and d.symbol = tds.symbol
where {{ filter_null_metrics(['o', 's', 'f', 'v', 'd']) }}
group by 1, 2
order by 1, 2