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
