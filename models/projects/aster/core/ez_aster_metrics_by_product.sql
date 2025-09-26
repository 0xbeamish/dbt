{{
    config(
        materialized='table',
        snowflake_warehouse='ASTER',
        database='ASTER',
        schema='core',
        alias='ez_metrics_by_product',
        tags=["ez_metrics"],
    )
 }}


with date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date_spine.date between '2025-09-17' and (to_date(sysdate()) - 1)
)

, aster_metrics as (
    select
        date,
        product,
        volume
    from {{ ref('fact_aster_metrics') }}
)

select
    d.date,
    m.product,
    SUM(m.volume) as volume
from date_spine d
left join aster_metrics m using(d.date)
group by 1, 2