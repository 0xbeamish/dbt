{{
    config(
        materialized="incremental",
        snowflake_warehouse="NOVA",
        database="nova",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with nova_dex_volumes as (
    select date, daily_volume as dex_volumes
    from {{ ref("fact_nova_daily_dex_volumes") }}
)
, market_metrics as (
    {{ get_coingecko_metrics('novadex') }}
)
, date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'nova_dex_volumes',
            'market_metrics'
        ]
    ) }}
)

select
    date_spine.date
    , 'nova' as artemis_id

    -- Standardized Metrics

    -- Market Metrics
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Data
    , nova_dex_volumes.dex_volumes as spot_volume

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join nova_dex_volumes using (date)
left join market_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
