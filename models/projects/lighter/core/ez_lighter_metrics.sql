{{
    config(
        materialized="incremental",
        snowflake_warehouse="LIGHTER",
        database='RESULTS',
        schema='EZ_METRICS',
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

WITH lighter_metrics AS (
    SELECT
        date,
        deposit,
        withdrawal,
        tvl,
        distinct_depositor,
        oi_notional_value * 2 as oi_notional_value,
        trade_count,
        volume,
        market_count,
        revenue,
        fees,
        perp_dau
    FROM {{ ref('fact_lighter_metrics') }}
)
, lighter_static_oi as (
    select
        day as date,
        total_open_interest as open_interest
    from {{ ref('lighter_open_interest') }}
)
, date_spine AS (
    select * 
    from {{ ref('dim_date_spine') }} 
    where date between '2025-01-17' and to_date(sysdate()) - 1
)

SELECT
    date_spine.date
    , 'lighter' as artemis_id

    -- Usage Data
    , lighter_metrics.deposit 
    , lighter_metrics.withdrawal
    , lighter_metrics.deposit - lighter_metrics.withdrawal as net_deposits
    , lighter_metrics.tvl
    , lighter_metrics.distinct_depositor as distinct_depositors
    , lighter_metrics.perp_dau
    , coalesce(lighter_metrics.oi_notional_value, lighter_static_oi.open_interest) as open_interest
    , lighter_metrics.trade_count as perp_txns
    , lighter_metrics.volume as perp_volume
    , lighter_metrics.market_count
    , lighter_metrics.revenue
    , lighter_metrics.fees
    , lighter_metrics.fees as perp_fees
    , coalesce(lighter_metrics.oi_notional_value, lighter_static_oi.open_interest) / lighter_metrics.volume as oi_by_volume_ratio

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
left join lighter_metrics using (date)
left join lighter_static_oi using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date, custom_healing_days=3) }}
and date_spine.date < to_date(sysdate())