{{
    config(
        materialized="incremental",
        snowflake_warehouse="ASTER",
        database="RESULTS",
        schema="EZ_METRICS",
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

{# TODO: Aster launched AsterChain (L1) in March 2026 — need to source chain-level
   metrics (txns, active addresses, fees, TVL, etc.) once data is available.
   Buybacks moved from BSC to AsterChain after Mar 27, so fact_aster_buybacks
   (currently BSC-only) needs an AsterChain data source to continue tracking. #}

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
      fee_24h as fees,
      revenue_24h as revenue
    from {{ ref("fact_aster_fees") }}
  ),
  buybacks as (
    select
      date,
      buyback as buybacks,
      buyback_native as buybacks_native,
      cumulative_buyback_native
    from {{ ref("fact_aster_buybacks") }}
  ),
  price_data as ({{ get_coingecko_metrics("aster-2") }}),
  defillama_tvl as (
    with base as (
      SELECT t.date, name, avg(tvl) as tvl FROM {{ ref('fact_defillama_protocol_tvls') }} t -- Use AVG to ensure we get one entry per date per protocol
      JOIN {{ ref('fact_defillama_protocols') }} p ON t.DEFILLAMA_PROTOCOL_ID = p.id
      WHERE TRUE
          AND name ilike 'aster%'
          AND chain in ('Multi-Chain', 'Binance')
      GROUP  BY 1, 2
    )
    select date, sum(tvl) as tvl from base group by date -- Use SUM because defillama provides TVL separetely for different Aster products
  )
  , date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date >= '2024-07-05' and date < to_date(sysdate()) -- 2024-07-05 is earliest date at which defillama provides TVL data since Aster was formed from the merger between Astherus and APX which operated back in 2024
  )
select
  d.date,
  'aster' as artemis_id,

  -- Market Data
  p.price,
  p.market_cap,
  p.fdmc,
  p.token_volume,

  -- Usage Data
  coalesce(m.open_interest, 0) as open_interest,
  coalesce(m.perp_volume, 0) as perp_volume,
  coalesce(m.perp_txns, 0)  as perp_txns,
  coalesce(m.spot_volume, 0) as spot_volume,
  coalesce(m.perp_volume, 0) + coalesce(m.spot_volume, 0) as volume,
  defillama_tvl.tvl as tvl,

  -- Financial Data
  coalesce(f.fees, 0) as fees,
  coalesce(f.revenue, 0) as revenue,
  coalesce(b.buybacks, 0) as buybacks,
  coalesce(b.buybacks_native, 0) as buybacks_native,
  coalesce(b.cumulative_buyback_native, 0) as cumulative_buyback_native,

  -- Turnover Data
  p.token_turnover_circulating,
  p.token_turnover_fdv,

  sysdate() as created_on,
  sysdate() as modified_on
from date_spine d
left join price_data p using(date)
left join metrics_daily m using(date)
left join fees f using(date)
left join buybacks b using(date)
left join defillama_tvl using(date)
where true
{{ ez_metrics_incremental("d.date", backfill_date) }}
and d.date < to_date(sysdate())
