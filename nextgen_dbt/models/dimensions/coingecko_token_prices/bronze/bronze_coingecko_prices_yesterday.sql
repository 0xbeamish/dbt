{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="coingecko_prices_yesterday",
    materialized="incremental",
    unique_key=["coingecko_id", "date"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'date')
    ],
    cluster_by=["date", "coingecko_id"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="BRONZE",
    schema="COINGECKO_TOKEN_PRICES",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_dimensions", false),
    group="dimensions"
) }}

-- Bronze layer: Assign yesterday's date to latest snapshot pricing data
-- 
-- This model takes deduplicated snapshot data and assigns yesterday's date to it.
-- This is a date transformation (business logic) and belongs in Bronze per layer rules.
-- 
-- PURPOSE:
-- Latest snapshot data represents current prices, but we need to assign them to specific dates
-- for time-series analysis. Yesterday's snapshot price is used for yesterday's date.
--
-- LEGACY MAPPING:
--   - Maps to: get_coingecko_price_with_latest.sql lines 7-10 (yesterday only)
--   - Maps to: get_coingecko_price_with_current_day.sql lines 21-23 (yesterday)
--   - Legacy: Selected from fact_coingecko_token_realtime_data with date = dateadd('day', -1, to_date(sysdate()))
--
-- INCREMENTAL PROCESSING:
--   - Takes deduplicated snapshot data from bronze_coingecko_latest_metrics_deduplicated
--   - Assigns yesterday's date: dateadd('day', -1, to_date(sysdate()))
--   - Filters out existing (coingecko_id, date) pairs from Bronze table during incremental runs
--   - Unique Key: ["coingecko_id", "date"] - one row per token for yesterday
--   - Merge Strategy: Uses unique_key to merge new rows, updating existing rows if they match
--   - Rationale: Date assignment is a transformation and belongs in Bronze. Silver will just union this with today's data.

select
    dateadd('day', -1, to_date(sysdate())) as date,  -- Assign yesterday's date
    lower(coingecko_id) as coingecko_id,
    token_current_price as price,
    -- Propagate metadata columns from bronze snapshot
    extraction_date,
    coingecko_timestamp_ms,
    source_system,
    source_table,
    row_created_at,
    current_timestamp::timestamp_ntz as row_updated_at
from {{ ref("bronze_coingecko_latest_metrics_deduplicated") }}
where date = (select max(date) from {{ ref("bronze_coingecko_latest_metrics_deduplicated") }})
{% if is_incremental() %}
    and (coingecko_id, dateadd('day', -1, to_date(sysdate()))) not in (
        select coingecko_id, date from {{ this }}
    )
{% endif %}

