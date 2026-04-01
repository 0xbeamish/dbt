{{
    config(
        materialized="incremental",
        snowflake_warehouse="BOBA",
        database="boba",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    boba_dex_volumes as (
        select date, coalesce(daily_volume, 0) as dex_volumes, coalesce(daily_volume_adjusted, 0) as adjusted_dex_volumes
        from {{ ref("fact_boba_daily_dex_volumes") }}
    ),
    market_metrics as ({{ get_coingecko_metrics('boba-network') }}),
    date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'boba_dex_volumes',
                'market_metrics'
            ]
        ) }}
    )
select
    date_spine.date
    , 'boba' as artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Data
    , boba_dex_volumes.dex_volumes as chain_spot_volume
    , boba_dex_volumes.adjusted_dex_volumes

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join boba_dex_volumes using (date)
left join market_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
