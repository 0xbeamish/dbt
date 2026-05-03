{{
    config(
        materialized="incremental",
        snowflake_warehouse="HYPERLIQUID",
        database='RESULTS',
        schema='EZ_METRICS',
        incremental_strategy="merge",
        unique_key=["date"],
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with hip4_metrics as (
    select
        date
        , sum(spot_txns) as spot_txns
        , max(spot_dau) as spot_dau
        , sum(spot_fees) as spot_fees
        , sum(spot_volume) as spot_volume
        , count(distinct outcome_id) as active_markets
    from {{ ref('fact_hyperliquid_hip4_metrics') }}
    group by 1
)
, date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date between (select min(date) from hip4_metrics) and to_date(sysdate())
)

select
    date_spine.date
    , 'hip4' as artemis_id
    , hip4_metrics.spot_txns
    , hip4_metrics.spot_dau
    , hip4_metrics.spot_fees
    , hip4_metrics.spot_fees as fees
    , hip4_metrics.spot_fees * 0.5 as spot_revenue
    , hip4_metrics.spot_fees * 0.5 as revenue
    , hip4_metrics.spot_volume
    , hip4_metrics.active_markets
    , null::float as open_interest

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join hip4_metrics
    on date_spine.date = hip4_metrics.date
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
