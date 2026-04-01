{{
    config(
        materialized="table",
        snowflake_warehouse="NOVA",
        database="nova",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with nova_dex_volumes as (
    select date, 'solana' as chain, daily_volume as dex_volumes
    from {{ ref("fact_nova_daily_dex_volumes") }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
        'nova_dex_volumes'
    ], column_name='chain') }}
)

select
    date_spine.date
    , 'nova' as artemis_id
    , date_spine.chain

    -- Standardized Metrics

    -- Usage Data
    , nova_dex_volumes.dex_volumes as spot_volume

from date_spine
left join nova_dex_volumes using (date, chain)
