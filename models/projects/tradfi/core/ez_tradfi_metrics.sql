{{
    config(
        materialized="incremental",
        snowflake_warehouse="TRADFI",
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

{# Daily TradFi futures rollup. Generic comp benchmark — not coupled to any
   specific perp DEX. Consumers (tradexyz dashboard, future Hyperliquid /
   dydx / Aevo / Robinhood comps) JOIN this with their own per-token ez at
   query time to compute cross-venue share-of-notional metrics.

   on_schema_change="append_new_columns" — new columns added in future PRs
   land on existing rows as NULL (still queryable; backfill via --full-refresh
   if you need historical values). Dropped columns are NOT removed from the
   physical table — schema drift accumulates silently across schema changes.
   This is the standard ez_metrics pattern (see ez_tradexyz_metrics, the
   polymarket / hyperliquid / hip3 ez models); intentional.

   Coverage as of 2026-05: 14 contracts spanning Indices (4), Commodities (8),
   FX (2). Single-stock futures aren't covered — they barely exist as a
   TradFi product; tradexyz equity perps comp via options notional in a
   future cube.

   Mirrors ez_tradexyz_metrics shape where conceptually applicable:
     futures_volume        analogous to perp_volume       (USD notional)
     volume_contracts      analogous to perp_txns         (count, not USD)
     indices_/commodities_/fx_futures_volume   per-asset-class buckets
   No open/closed split here — TradFi futures aren't traded outside their
   exchange hours, so the entire daily volume is "underlying_open" by
   construction.
#}

{% set backfill_date = var("backfill_date", None) %}

WITH
    date_spine AS (
        SELECT date_spine.date
        FROM {{ ref('dim_date_spine') }} date_spine
        WHERE date_spine.date >= '2025-10-13'
            AND date_spine.date < TO_DATE(SYSDATE())
    )
    , aggregated AS (
        SELECT
            date
            , SUM(usd_notional) AS futures_volume
            , SUM(volume_contracts) AS volume_contracts
            , SUM(IFF(asset_class = 'Indices', usd_notional, 0))
                AS indices_futures_volume
            , SUM(IFF(asset_class = 'Commodities', usd_notional, 0))
                AS commodities_futures_volume
            , SUM(IFF(asset_class = 'FX', usd_notional, 0))
                AS fx_futures_volume
            -- Sub-class buckets for finer-grained dashboard chart breakdowns
            , SUM(IFF(sub_class = 'Metals', usd_notional, 0))
                AS metals_futures_volume
            , SUM(IFF(sub_class = 'Energy', usd_notional, 0))
                AS energy_futures_volume
            , SUM(IFF(sub_class = 'Equity-Index', usd_notional, 0))
                AS equity_index_futures_volume
            , SUM(IFF(sub_class = 'FX-G10', usd_notional, 0))
                AS fx_g10_futures_volume
        FROM {{ ref('fact_tradfi_futures_daily') }}
        WHERE usd_notional IS NOT NULL
        GROUP BY 1
    )

SELECT
    date_spine.date
    , 'tradfi' AS artemis_id
    , aggregated.futures_volume
    , aggregated.volume_contracts
    -- Per-asset-class decomposition
    , aggregated.indices_futures_volume
    , aggregated.commodities_futures_volume
    , aggregated.fx_futures_volume
    -- Per-sub-class decomposition
    , aggregated.metals_futures_volume
    , aggregated.energy_futures_volume
    , aggregated.equity_index_futures_volume
    , aggregated.fx_g10_futures_volume
    , sysdate() AS created_on
    , sysdate() AS modified_on
FROM date_spine
LEFT JOIN aggregated
    ON date_spine.date = aggregated.date
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < TO_DATE(SYSDATE())
