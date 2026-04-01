{{
    config(
        materialized="incremental",
        snowflake_warehouse="Solfi",
        database="solfi",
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

WITH solfi_metrics AS (
    SELECT
        date,
        SUM(dau) as dau,
        SUM(volume) as volume,
        SUM(txns) as txns
    FROM {{ ref('fact_solfi_metrics') }}
    GROUP BY 1
)
, date_spine AS (
    select * 
    from {{ ref('dim_date_spine') }} 
    where date between (select min(date) from {{ ref('fact_solfi_metrics') }}) and to_date(sysdate()) - 1
)

SELECT
    date_spine.date
    , 'solfi' as artemis_id

    -- Usage Data
    , solfi_metrics.dau as spot_dau
    , solfi_metrics.dau as dau
    , solfi_metrics.txns as spot_txns
    , solfi_metrics.txns as txns
    , solfi_metrics.volume as spot_volume

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
left join solfi_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date, custom_healing_days=3) }}
and date_spine.date < to_date(sysdate())

