{{
    config(
        materialized="incremental",
        snowflake_warehouse="ASTER",
        database="aster",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
  metrics as (
    select
      date,
      case when product = 'perp' then volume else 0 end as perp_volume,
      case when product = 'spot' then volume else 0 end as spot_volume,
      case when product = 'perp' then total_trades else 0 end as perp_txns,
      case when product = 'perp' then open_interest else 0 end as open_interest
    from {{ ref("fact_aster_metrics") }}
  ),
  metrics_daily as (
    select
      date,
      sum(perp_volume) as perp_volume,
      sum(spot_volume) as spot_volume,
      sum(perp_txns)  as perp_txns,
      sum(open_interest) as open_interest
    from metrics
    group by date
  ),
  fees as (
    select
      cast(date as date) as date,
      fee_24h as fees
    from {{ ref("fact_aster_fees") }}
  ),
  price_data as ({{ get_coingecko_metrics("aster-2") }}),
  date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date >= '2025-09-17' and date < to_date(sysdate())
  )
select
  d.date,
  'aster' as artemis_id,

  p.price,
  p.market_cap,
  p.fdmc,
  p.token_volume,

  coalesce(m.open_interest, 0) as open_interest,
  coalesce(m.perp_volume, 0) as perp_volume,
  coalesce(m.perp_txns, 0)  as perp_txns,
  coalesce(m.spot_volume, 0) as spot_volume,
  coalesce(m.perp_volume, 0) + coalesce(m.spot_volume, 0) as volume,

  coalesce(f.fees, 0) as fees,

  p.token_turnover_circulating,
  p.token_turnover_fdv,

  sysdate() as created_on,
  sysdate() as modified_on
from date_spine d
left join price_data p using(date)
left join metrics_daily m using(date)
left join fees f using(date)
where true
{{ ez_metrics_incremental("d.date", backfill_date) }}
and d.date < to_date(sysdate())