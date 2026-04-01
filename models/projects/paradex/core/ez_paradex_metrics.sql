{{
    config(
        materialized="incremental",
        snowflake_warehouse="PARADEX",
        database="paradex",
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

with
  metrics as (
    select
      date,
      tvl,
      perp_volume,
      perp_dau,
      perp_fees,
      perp_txns,
      perp_orders,
      perp_liquidations,
      open_interest
    from {{ ref("fact_paradex_metrics") }}
  ),
  date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date < to_date(sysdate())
      and date >= (SELECT MIN(date) FROM {{ ref("fact_paradex_metrics") }})
  )
select
  date_spine.date,
  'paradex' as artemis_id,

  m.tvl,
  m.perp_volume,

  m.perp_dau,
  m.perp_dau as dau,
  m.perp_fees,
  m.perp_fees as fees,
  m.perp_txns,
  m.perp_txns as txns,

  m.perp_fees as revenue,

  m.perp_orders,
  m.perp_liquidations as perp_liquidation,
  m.open_interest,
  m.open_interest / m.perp_volume as oi_by_volume_ratio,

  sysdate() as created_on,
  sysdate() as modified_on
from date_spine
left join metrics m using(date)
where true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
and date_spine.date < to_date(sysdate())