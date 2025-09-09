{{
    config(
        materialized="incremental",
        snowflake_warehouse="WORLD_LIBERTY_FINANCIAL",
        database="WORLD_LIBERTY_FINANCIAL",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date between '2025-08-30' and to_date(sysdate())
)


, market_metrics as ({{ get_coingecko_metrics("world-liberty-financial") }})

select
    date_spine.date as date
    , 'world_liberty_financial' as artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price as price
    , market_metrics.market_cap as market_cap
    , market_metrics.fdmc as fdmc
    , market_metrics.token_volume as token_volume

    -- Turnover Data
    , market_metrics.token_turnover_circulating as token_turnover_circulating
    , market_metrics.token_turnover_fdv as token_turnover_fdv

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join market_metrics using(date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())