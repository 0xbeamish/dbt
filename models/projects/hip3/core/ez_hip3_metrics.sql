{{
    config(
        materialized="incremental",
        snowflake_warehouse="HIP3",
        database="HIP3",
        schema="core",
        alias="ez_metrics",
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

with hip3_metrics as (
    select
        date
        , sum(perp_txns) as perp_txns
        , max(perp_dau) as perp_dau
        , sum(fees) as perp_fees
        , sum(volume) as perp_volume
        , sum(open_interest) as open_interest
    from {{ ref('fact_hyperliquid_hip3_metrics') }}
    group by 1
)
, date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date between (select min(date) from hip3_metrics) and to_date(sysdate())
)

select
    date_spine.date
    , 'hip3' as artemis_id
    , hip3_metrics.perp_txns
    , hip3_metrics.perp_dau
    , hip3_metrics.perp_fees
    , hip3_metrics.perp_fees * 0.5 as perp_revenue
    , hip3_metrics.perp_volume
    , hip3_metrics.open_interest

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join hip3_metrics
    on date_spine.date = hip3_metrics.date
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())