{{
    config(
        materialized="table",
        snowflake_warehouse="BONK",
        database="BONK",
        schema="core",
        alias="ez_metrics_by_category",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

with date_spine as (
    select d.date
    from {{ ref('dim_date_spine') }} d
    where d.date between date '2023-08-16' and (to_date(sysdate()) - 1)
)
, price_data as ({{ get_coingecko_metrics("bonk") }})

-- normalize sources to a single shape
, src as (
    select
        f.date,
        'letsbonk' as category,
        f.launchpad_dau      as dau,
        f.launchpad_txns     as txns,
        f.launchpad_volume   as volume,
        f.launchpad_fees     as fees,
        f.buybacks           as revenue
    from {{ ref('fact_letsbonk_metrics') }} f

    union all

    select
        b.date,
        'bonkbot' as category,
        b.dau,
        b.txns,
        b.volume,
        b.fees,
        (b.bonk_burned * p.price) as revenue
    from {{ ref('fact_bonkbot_metrics') }} b
    left join price_data p using (date)
)

-- explicit category list (or derive via select distinct category from src)
, categories as (
    select 'letsbonk' as category
    union all
    select 'bonkbot'
)

-- dense grid + zero fill
select
    ds.date,
    c.category,
    coalesce(s.dau, 0)     as dau,
    coalesce(s.volume, 0)  as spot_volume,
    coalesce(s.fees, 0)    as fees,
    coalesce(s.revenue, 0) as revenue
from date_spine ds
cross join categories c
left join src s
  on s.date = ds.date
 and s.category = c.category
where ds.date < to_date(sysdate())
order by 1, 2