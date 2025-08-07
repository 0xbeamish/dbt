{{
    config(
        materialized="table",
        snowflake_warehouse="CORN",
        database="corn",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics"],
    )
}}
with corn_dex_volumes as (
    select date, daily_volume as dex_volumes, daily_volume_adjusted as adjusted_dex_volumes
        from {{ ref("fact_corn_daily_dex_volumes") }}
)
, date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date < to_date(sysdate())
        and date >= (select min(date) from corn_dex_volumes)
)

select
    date_spine.date
    , 'corn' as artemis_id
    , 'corn' as chain
    
    -- Standardized Metrics

    -- Usage Data
    , corn_dex_volumes.dex_volumes as spot_volume
    , corn_dex_volumes.adjusted_dex_volumes

from date_spine
left join corn_dex_volumes using (date)
