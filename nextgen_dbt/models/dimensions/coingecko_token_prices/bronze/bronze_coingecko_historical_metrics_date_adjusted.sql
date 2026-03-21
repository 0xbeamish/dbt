{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="historical_metrics_date_adjusted",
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

-- Bronze layer: Date adjustment logic (business logic)
-- Shift the date back one day to match user expectations
--
-- CoinGecko considers ETH price for March 14 to be ETH price at 12:01am UTC.
-- Instead, users typically conceptualize ETH price on Mar 14 at 12:01am UTC to actually
-- be the end-of-day price of Mar 13 (not Mar 14). We want to reflect what users expect.
--
-- Logic: LEFT JOIN to get the next day's price and assign it to the current date
-- Example: March 13 row gets March 14's price, March 14 row gets March 15's price, etc.
-- This is business logic and belongs in Bronze.
--
-- LEGACY MAPPING:
--   - Maps to: fact_coingecko_token_date_adjusted.sql (entire file, lines 1-24)
--   - Legacy approach: Self-join with dateadd('day', -1, t2.date) (lines 16-20)
--   - NextGen approach: EXACT REPLICATION of legacy LEFT JOIN logic
--   - Filters: Legacy filters 'x0' and null prices (lines 22-23) - same logic here
--
-- INCREMENTAL PROCESSING:
--   - Applies LEFT JOIN to shift prices forward by one day (date adjustment logic)
--   - Filters out problematic tokens (e.g., 'x0') and null prices
--   - Date-based filter: t1.date >= dateadd(day, -lookback_days, sysdate()) (sysdate-aligned lookback)
--   - Excludes yesterday and today during incremental runs (those dates handled by latest snapshot in Silver)
--   - Filters out existing (coingecko_id, date) pairs from Bronze table during incremental runs
--   - Unique Key: ["coingecko_id", "date"] - preserves all historical dates
--   - Merge Strategy: Uses unique_key to merge new rows, updating existing rows if they match
--   - Rationale: 3-day lookback ensures we reprocess recent dates to catch updates from upstream bronze_combined table.
--     LEFT JOIN requires next day's data, so processing recent dates ensures complete date-adjusted data

-- Legacy: fact_coingecko_token_date_adjusted.sql EXACT REPLICATION (lines 9-24)
-- Legacy: t1 references fact_coingecko_token, t2 references fact_coingecko_token with date shift
-- NextGen: t1 references bronze_coingecko_historical_metrics, t2 references bronze_coingecko_historical_metrics with date shift
-- EXACT SAME LOGIC: LEFT JOIN with dateadd('day', -1, t2.date)
select
    t1.date,
    lower(t1.coingecko_id) as coingecko_id,
    -- Legacy: fact_coingecko_token_date_adjusted.sql line 12 - t2.token_price_usd as shifted_token_price_usd
    t2.token_price_usd as shifted_token_price_usd,
    -- Legacy: fact_coingecko_token_date_adjusted.sql line 13 - t2.token_market_cap as shifted_token_market_cap
    t2.token_market_cap as shifted_token_market_cap,
    -- Legacy: fact_coingecko_token_date_adjusted.sql line 14 - t2.token_h24_volume_usd as shifted_token_h24_volume_usd
    t2.token_h24_volume_usd as shifted_token_h24_volume_usd,
    -- Legacy: fact_coingecko_token_date_adjusted.sql line 15 - t2.token_circulating_supply as shifted_token_circulating_supply
    t2.token_circulating_supply as shifted_token_circulating_supply,
    -- Propagate metadata columns from t1 (not in legacy, but needed for NextGen debugging)
    t1.extraction_date,
    t1.coingecko_timestamp_ms,
    -- Metadata columns for debugging and lineage tracking (standardized order)
    t1.source_system,
    t1.source_table,
    t1.row_created_at,
    current_timestamp::timestamp_ntz as row_updated_at  -- When this row was last updated in this table
from {{ ref("bronze_coingecko_historical_metrics") }} as t1
left join
    {{ ref("bronze_coingecko_historical_metrics") }} as t2
    on t1.coingecko_id = t2.coingecko_id
    and t1.date = dateadd('day', -1, t2.date)
where
    -- Legacy: fact_coingecko_token_date_adjusted.sql line 22 - filters 'x0'
    t1.coingecko_id != 'x0'  -- x0 is a memecoin with a stupidly large total supply (1^76)
    -- Legacy: fact_coingecko_token_date_adjusted.sql line 23 - filters null prices
    and t2.token_price_usd is not null
{% if is_incremental() %}
    -- 3-day lookback for reprocessing recent dates, but exclude yesterday and today
    -- because those dates are handled by latest snapshot in silver layer
    -- This matches legacy behavior: fact_coingecko_token_date_adjusted_gold has all dates,
    -- but macros only use dates < yesterday from it
    and t1.date >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
    and t1.date < dateadd(day, -1, to_date(sysdate()))  -- Exclude yesterday and today
{% endif %}

