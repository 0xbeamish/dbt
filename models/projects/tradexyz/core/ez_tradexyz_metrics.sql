{{
    config(
        materialized="incremental",
        snowflake_warehouse="TRADEXYZ",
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

{# Market deployer take rate. HIP-3 spec — TradeXYZ pays 50% of trading
   fees back to the deployer of each market. Codified as a Jinja variable
   so a future protocol change (or per-deployer override) is a one-line
   edit, not a search-and-replace across multiple ez models. #}
{% set MARKET_DEPLOYER_TAKE_RATE = 0.50 %}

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
            , MAX(perp_dau) AS perp_dau
            , SUM(perp_txns) AS perp_txns
            , SUM(perp_fees) AS perp_fees
            , SUM(perp_volume) AS perp_volume
            , SUM(open_interest) AS open_interest
        FROM {{ ref('fact_tradexyz_metrics') }}
        GROUP BY 1
    )
    , market_share_data AS (
        SELECT
            date
            , volume_market_share
            , cumulative_xyz_volume
        FROM {{ ref('fact_tradexyz_market_share') }}
    )
    -- Weekend = Friday after 4pm ET through Sunday before 6pm ET (TradFi closed hours)
    , weekend_volume_data AS (
        SELECT
            trade_timestamp::date AS date
            , SUM(CASE
                WHEN DAYOFWEEK(CONVERT_TIMEZONE('UTC', 'America/New_York', trade_timestamp)) = 5
                    AND HOUR(CONVERT_TIMEZONE('UTC', 'America/New_York', trade_timestamp)) >= 16
                    THEN price * size / 2
                WHEN DAYOFWEEK(CONVERT_TIMEZONE('UTC', 'America/New_York', trade_timestamp)) = 6
                    THEN price * size / 2
                WHEN DAYOFWEEK(CONVERT_TIMEZONE('UTC', 'America/New_York', trade_timestamp)) = 0
                    AND HOUR(CONVERT_TIMEZONE('UTC', 'America/New_York', trade_timestamp)) < 18
                    THEN price * size / 2
                ELSE 0
            END) AS weekend_perp_volume
        FROM {{ ref('fact_hyperliquid_perp_trades') }}
        WHERE base_asset ILIKE 'xyz:%'
        GROUP BY 1
    )
    -- Volume-weighted mean funding rate across the entire xyz: book per day.
    -- Sourced from staging fact_tradexyz_metrics (per-symbol funding_rate × perp_volume),
    -- not from ez_tradexyz_metrics_by_token, to preserve the staging->mart layer
    -- direction (no DAG inversion).
    , funding_rate_data AS (
        SELECT
            date
            , SUM(perp_volume * funding_rate) / NULLIF(SUM(perp_volume), 0)
                AS book_mean_funding_rate
        FROM {{ ref('fact_tradexyz_metrics') }}
        WHERE funding_rate IS NOT NULL
            AND perp_volume > 0
        GROUP BY 1
    )
    , session_volume_data AS (
        SELECT
            date
            , underlying_open_volume
            , underlying_closed_volume
            , tradfi_rth_volume
            , tradfi_ah_volume
            , weekday_volume
            , weekend_volume_utc
            , equities_open_volume
            , equities_closed_volume
            , indices_open_volume
            , indices_closed_volume
            , commodities_open_volume
            , commodities_closed_volume
            , fx_open_volume
            , fx_closed_volume
            , crypto_open_volume
            , crypto_closed_volume
            , total_volume AS session_total_volume
        FROM {{ ref('fact_tradexyz_session_volume') }}
    )

SELECT
    date_spine.date
    , 'tradexyz' as artemis_id
    , aggregated.perp_dau AS perp_dau
    , aggregated.perp_txns AS perp_txns
    , aggregated.perp_fees AS perp_fees
    -- Market deployer revenue (see MARKET_DEPLOYER_TAKE_RATE Jinja var above)
    , aggregated.perp_fees * {{ MARKET_DEPLOYER_TAKE_RATE }} AS perp_revenue
    , aggregated.perp_fees * {{ MARKET_DEPLOYER_TAKE_RATE }} AS revenue
    , aggregated.perp_volume AS perp_volume
    , aggregated.open_interest AS open_interest
    , weekend_volume_data.weekend_perp_volume

    -- After-hours / weekend cuts (asset-class-aware via fact_tradexyz_session_volume)
    , session_volume_data.underlying_open_volume
    , session_volume_data.underlying_closed_volume
    , session_volume_data.tradfi_rth_volume
    , session_volume_data.tradfi_ah_volume
    , session_volume_data.weekday_volume
    , session_volume_data.weekend_volume_utc

    -- Per-asset-class open/closed decomposition
    , session_volume_data.equities_open_volume
    , session_volume_data.equities_closed_volume
    , session_volume_data.indices_open_volume
    , session_volume_data.indices_closed_volume
    , session_volume_data.commodities_open_volume
    , session_volume_data.commodities_closed_volume
    , session_volume_data.fx_open_volume
    , session_volume_data.fx_closed_volume
    , session_volume_data.crypto_open_volume
    , session_volume_data.crypto_closed_volume
    , session_volume_data.session_total_volume

    -- market share metrics
    , market_share_data.volume_market_share
    , market_share_data.cumulative_xyz_volume

    -- Book-level funding scalar. The cross-venue (tradexyz vs TradFi futures)
    -- share metric used to live here too, but moved out — it's a JOIN of
    -- ez_tradexyz_metrics_by_token × ez_tradfi_metrics_by_token that consumers
    -- can do at query time. Decoupling keeps the tradfi side reusable for any
    -- perp-DEX comp (Hyperliquid HyperCore, dydx, Aevo, Robinhood).
    , funding_rate_data.book_mean_funding_rate

    -- timestamp columns
    , sysdate() AS created_on
    , sysdate() AS modified_on
FROM date_spine
LEFT JOIN aggregated
    ON date_spine.date = aggregated.date
LEFT JOIN market_share_data
    ON date_spine.date = market_share_data.date
LEFT JOIN weekend_volume_data
    ON date_spine.date = weekend_volume_data.date
LEFT JOIN session_volume_data
    ON date_spine.date = session_volume_data.date
LEFT JOIN funding_rate_data
    ON date_spine.date = funding_rate_data.date
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < TO_DATE(SYSDATE())
{# Refuse to insert a row when none of the required upstream facts have
   landed for this date yet. Without this guard, the LEFT JOINs above
   produce a phantom row with all NULL data columns, which then gets
   pinned in the table by merge_update_columns=[] (project convention)
   and stays NULL forever even after upstream catches up. The check
   covers the three independent staging facts driving distinct columns:
   fact_tradexyz_metrics (perp_volume / perp_dau / perp_fees / open_interest),
   fact_tradexyz_session_volume (after-hours buckets),
   fact_tradexyz_market_share (volume_market_share / cumulative).
   When any single one has data we keep the row (the rest backfill
   surgically via --vars '{"backfill_columns":[...]}'); when none has
   data the row is purely speculative and we skip it. #}
AND (aggregated.date IS NOT NULL
     OR session_volume_data.date IS NOT NULL
     OR market_share_data.date IS NOT NULL)

