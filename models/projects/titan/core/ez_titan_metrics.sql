{{
    config(
        materialized="incremental",
        snowflake_warehouse="TITAN",
        database="titan",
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

WITH titan_metrics AS (
    SELECT
        date,
        SUM(dau) as dau,
        SUM(volume) as volume,
        SUM(txns) as txns
    FROM {{ ref('fact_titan_metrics') }}
    GROUP BY 1
)
, titan_txn_info AS (
    SELECT
        date,
        success_pct,
        failed_txns,
        success_txns
    FROM {{ ref('fact_titan_txn_info') }}
)
, date_spine AS (
    select * 
    from {{ ref('dim_date_spine') }} 
    where date between '2024-11-07' and to_date(sysdate()) - 1
)

SELECT
    date_spine.date
    , 'titan' as artemis_id

    -- Usage Data
    , titan_metrics.dau as aggregator_dau
    , titan_metrics.dau as dau
    , titan_metrics.volume as aggregator_volume
    , titan_metrics.txns as aggregator_txns
    , titan_txn_info.success_pct as txn_success_percentage

    , 0 as aggregator_fees
    , 0 as revenue

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
left join titan_metrics using (date)
left join titan_txn_info using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date, custom_healing_days=3) }}
and date_spine.date < to_date(sysdate())