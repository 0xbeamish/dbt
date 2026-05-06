{{
    config(
        materialized="table",
        snowflake_warehouse="AEVO",
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}


with
    trading_volume_data as (
        select date, trading_volume, chain
        from {{ ref("fact_aevo_trading_volume") }}
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=['trading_volume_data'],
            column_name='chain'
        ) }}
    )

select
    date_spine.date,
    'aevo' as artemis_id,
    date_spine.chain,

    --Usage Data
    trading_volume_data.trading_volume as perp_volume

from date_spine
left join trading_volume_data using (date, chain)
