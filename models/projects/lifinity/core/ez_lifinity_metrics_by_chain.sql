{{
    config(
        materialized="table",
        snowflake_warehouse="LIFINITY",
        database="lifinity",
        schema="core",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias="ez_metrics_by_chain"
    )
}}

with 
    lifinity_dex_volumes as (
        select date, daily_volume as dex_volumes
        from {{ ref("fact_lifinity_dex_volumes") }}
    )
    , date_spine AS (
        SELECT
            date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= (SELECT MIN(date) FROM lifinity_dex_volumes)
        AND date < to_date(sysdate())
    )
select
    ds.date
    , 'lifinity' as artemis_id
    , 'solana' as chain

    -- Standardized Metrics

    -- Usage Data
    , ldv.dex_volumes as spot_volume

from date_spine ds
left join lifinity_dex_volumes ldv using (date)
