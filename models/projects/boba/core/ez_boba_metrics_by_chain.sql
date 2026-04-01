{{
    config(
        materialized="table",
        snowflake_warehouse="BOBA",
        database="boba",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    boba_dex_volumes as (
        select date, 'boba' as chain, coalesce(daily_volume, 0) as dex_volumes
        from {{ ref("fact_boba_daily_dex_volumes") }}
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=['boba_dex_volumes'],
            column_name='chain'
        ) }}
    )

select
    date_spine.date
    , 'boba' as artemis_id
    , date_spine.chain

    -- Standardized Metrics

    -- Usage Data
    , boba_dex_volumes.dex_volumes as chain_spot_volume

from date_spine
left join boba_dex_volumes using (date, chain)
