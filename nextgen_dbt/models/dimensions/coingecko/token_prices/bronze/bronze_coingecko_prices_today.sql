-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="coingecko_prices_today",
    materialized="incremental",
    unique_key=["coingecko_id", "date"],
    incremental_strategy="merge",
    cluster_by=["date", "coingecko_id"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="BRONZE",
    schema="COINGECKO_TOKEN_PRICES",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_coingecko", false)
) }}

-- Bronze layer: Assign today's date to latest snapshot pricing data
--
-- This model takes deduplicated snapshot data and assigns today's date to it.
-- This is a date transformation (business logic) and belongs in Bronze per layer rules.
--
-- PURPOSE:
-- Latest snapshot data represents current prices, but we need to assign them to specific dates
-- for time-series analysis. Today's snapshot price is used for today's date.
--
-- LEGACY MAPPING:
--   - Maps to: get_coingecko_price_with_current_day.sql lines 24-27 (today's price)
--   - Legacy: Selected from fact_coingecko_token_realtime_data with date = to_date(sysdate())
--
-- INCREMENTAL PROCESSING:
--   - Takes deduplicated snapshot data from bronze_coingecko_latest_metrics_deduplicated
--   - Assigns today's date: to_date(sysdate())
--   - Filters out existing (coingecko_id, date) pairs from Bronze table during incremental runs
--   - Unique Key: ["coingecko_id", "date"] - one row per token for today
--   - Merge Strategy: Uses unique_key to merge new rows, updating existing rows if they match
--   - Rationale: Date assignment is a transformation and belongs in Bronze. Silver will just union this with yesterday's data.
--
-- DAILY-EXTRACTION FALLBACK (issue #4170):
-- CoinGecko's realtime endpoint (/coins/markets) silently dropped ~423 bridged-variant
-- coingecko_ids on 2026-02-04, leaving silver max(date) for those IDs frozen at today-2.
-- Daily endpoint (/coins/{id}/market_chart) still returns full coverage. To rescue bridged
-- variants without new API load, we UNION ALL a fallback branch that pulls today's row from
-- bronze_coingecko_historical_metrics for any coingecko_id NOT present in the realtime dedup
-- table at its latest snapshot date. See Samir's investigation:
-- ~/farm-artemis-data/samir/planning/2026-04-30-bridged-coingecko-cadence.md (Option 1).

with realtime_path as (
    select
        to_date(sysdate()) as date,
        lower(coingecko_id) as coingecko_id,
        token_current_price as price,
        extraction_date,
        coingecko_timestamp_ms,
        source_system,
        source_table,
        row_created_at,
        current_timestamp::timestamp_ntz as row_updated_at
    from {{ ref("bronze_coingecko_latest_metrics_deduplicated") }}
    where date = (select max(date) from {{ ref("bronze_coingecko_latest_metrics_deduplicated") }})
),

daily_fallback as (
    -- 2-day lookback (today / today-1 / today-2): the daily-extraction job that feeds
    -- bronze_coingecko_historical_metrics runs asynchronously to this model, so today's
    -- row may not have landed yet on a given build. Picking the most recent date per
    -- coingecko_id within the lookback window gives a defensive read that doesn't depend
    -- on the orchestrator's cross-job ordering between extraction and bronze build.
    --
    -- NOT EXISTS (vs NOT IN): NULL-safe set-difference. A NULL coingecko_id in
    -- realtime_path would make a NOT IN evaluate to NULL for every row and silently
    -- zero the fallback.
    select
        to_date(sysdate()) as date,
        lower(h.coingecko_id) as coingecko_id,
        h.token_price_usd as price,
        h.extraction_date,
        h.coingecko_timestamp_ms,
        h.source_system,
        h.source_table,
        h.row_created_at,
        current_timestamp::timestamp_ntz as row_updated_at
    from {{ ref("bronze_coingecko_historical_metrics") }} h
    where h.date >= dateadd('day', -2, to_date(sysdate()))
      and h.date <= to_date(sysdate())
      and not exists (
          select 1 from realtime_path rp
          where rp.coingecko_id = lower(h.coingecko_id)
      )
    qualify row_number() over (partition by lower(h.coingecko_id) order by h.date desc) = 1
),

unioned as (
    select * from realtime_path
    union all
    select * from daily_fallback
)

select *
from unioned
{% if is_incremental() %}
where (coingecko_id, date) not in (
    select coingecko_id, date from {{ this }}
)
{% endif %}
