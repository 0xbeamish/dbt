{{
    config(
        materialized="incremental",
        snowflake_warehouse="LIFINITY",
        database="lifinity",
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

with lifinity_dex_volumes as (
    select date, daily_volume as dex_volumes
    from {{ ref("fact_lifinity_dex_volumes") }}
)
, market_metrics as (
    {{ get_coingecko_metrics('lifinity') }}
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
    
    -- Standardized Metrics
    
    -- Market Metrics
    , mm.price
    , mm.market_cap
    , mm.fdmc
    , mm.token_volume

    -- Usage Data
    , ldv.dex_volumes as spot_volume

    -- Token Turnover/Other Data
    , mm.token_turnover_circulating
    , mm.token_turnover_fdv
    
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine ds
left join lifinity_dex_volumes ldv using (date)
left join market_metrics mm using (date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())
