{{
    config(
        materialized="incremental",
        snowflake_warehouse="CORN",
        database="corn",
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

with corn_dex_volumes as (
    select date, daily_volume as dex_volumes, daily_volume_adjusted as adjusted_dex_volumes
        from {{ ref("fact_corn_daily_dex_volumes") }}
)
, market_metrics as (
    {{ get_coingecko_metrics('corn-3') }}
)
, date_spine AS (
    select
        date
    from {{ ref("dim_date_spine") }}
    where date < to_date(sysdate())
        and date >= (select min(date) from market_metrics)
)

select
    date_spine.date
    , 'corn' as artemis_id
    
    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_turnover_circulating

    -- Usage Data
    , dex_volumes as chain_spot_volume
    , adjusted_dex_volumes

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_fdv
    , market_metrics.token_volume

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join corn_dex_volumes using (date)
left join market_metrics using (date)
where true
{{ ez_metrics_incremental("date", backfill_date) }}
and date < to_date(sysdate())