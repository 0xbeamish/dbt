{{
    config(
        materialized="incremental",
        snowflake_warehouse="DFLOW",
        database="DFLOW",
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

WITH dflow_metrics AS (
    SELECT
        date,
        SUM(dau) as dau,
        SUM(volume) as volume,
        SUM(txns) as txns
    FROM {{ ref('fact_dflow_metrics') }}
    GROUP BY 1
)
, date_spine AS (
    select * 
    from {{ ref('dim_date_spine') }} 
    where date between '2024-06-13' and to_date(sysdate()) - 1
)

SELECT
    date_spine.date
    , 'dflow' as artemis_id

    -- Usage Data
    , dflow_metrics.dau as aggregator_dau
    , dflow_metrics.dau as dau
    , dflow_metrics.volume as aggregator_volume
    , dflow_metrics.txns as aggregator_txns

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
left join dflow_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date, custom_healing_days=3) }}
and date_spine.date < to_date(sysdate())