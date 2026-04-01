{{
    config(
        materialized='incremental',
        snowflake_warehouse='LUCK_IO',
        database='LUCK_IO',
        schema='core',
        alias='ez_metrics',
        incremental_strategy='merge',
        unique_key='date',
        on_schema_change='append_new_columns',
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with luck_io_metrics as (
    SELECT 
        day as date,
        active_players as dau,
        volume_usd as volume,
        casino_margin_usd as casino_margin,
        loss_win_ratio as loss_win_ratio,
        bankroll_usd as bankroll,
        winners as winners,
        losers as losers
    FROM {{ ref('fact_luck_io_metrics') }}
)

, date_spine AS (
  SELECT date
  FROM {{ ref('dim_date_spine') }}
  WHERE date BETWEEN DATE '2025-05-16' AND TO_DATE(SYSDATE())
)

select
    date_spine.date
    , 'luck_io' as artemis_id


    -- Usage Data
    , luck_io_metrics.dau
    , luck_io_metrics.volume as spot_volume
    , luck_io_metrics.casino_margin as casino_profit_and_loss
    , luck_io_metrics.loss_win_ratio
    , luck_io_metrics.bankroll
    , luck_io_metrics.winners
    , luck_io_metrics.losers


    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join luck_io_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())