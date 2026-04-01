{{
    config(
        materialized="incremental",
        snowflake_warehouse="EDGEX",
        database="edgex",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH edgex_metrics AS (
    SELECT
        date,
        SUM(open_interest) as open_interest,
        SUM(perp_volume) as perp_volume,
        SUM(perp_txns) as perp_txns,
        SUM(perp_fees) as perp_fees,
        SUM(perp_revenue) as revenue,
        SUM(tvl) as tvl
    FROM {{ ref('fact_edgex_metrics') }}
    GROUP BY 1
)
, date_spine AS (
    select * 
    from {{ ref('dim_date_spine') }} 
    where date between '2025-03-05' and to_date(sysdate())
)

SELECT
    date_spine.date
    , 'edgex' as artemis_id

    -- Usage Data
    , edgex_metrics.open_interest as open_interest
    , edgex_metrics.perp_volume as perp_volume
    , edgex_metrics.perp_txns as perp_txns
    , edgex_metrics.tvl as tvl
    , edgex_metrics.perp_fees as perp_fees
    , edgex_metrics.perp_fees as fees
    , edgex_metrics.revenue as revenue

    , open_interest / perp_volume as oi_by_volume_ratio

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
left join edgex_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date, custom_healing_days=3) }}
and date_spine.date < to_date(sysdate())