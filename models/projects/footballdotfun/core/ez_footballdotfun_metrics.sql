{{
    config(
        materialized="incremental",
        snowflake_warehouse="FOOTBALLDOTFUN",
        database="footballdotfun",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH footballdotfun_metrics AS (
    SELECT
        date,
        fees,
        dau,
        txns,
        tvl,
        volume
    FROM {{ ref('fact_footballdotfun_metrics') }}
)
, date_spine AS (
    select * 
    from {{ ref('dim_date_spine') }} 
    where date between '2025-08-12' and to_date(sysdate()) - 1
)

SELECT
    date_spine.date
    , 'footballdotfun' as artemis_id

    -- Usage Data
    , footballdotfun_metrics.dau
    , footballdotfun_metrics.txns
    , footballdotfun_metrics.tvl
    , footballdotfun_metrics.volume

    -- Fee Data
    , footballdotfun_metrics.fees

    -- Financial Statements
    , footballdotfun_metrics.fees as revenue
    , footballdotfun_metrics.fees as passive_revenue

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
left join footballdotfun_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())