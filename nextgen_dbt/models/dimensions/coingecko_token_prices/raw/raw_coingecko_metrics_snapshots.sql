{% set lookback_days = var('lookback_days', 3) %}

{{ config(
    alias="coingecko_metrics_snapshots",
    materialized="incremental",
    unique_key=["coingecko_id", "extraction_date"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'extraction_date')
    ],
    cluster_by=["extraction_date", "coingecko_id"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="RAW",
    schema="COINGECKO_TOKEN_PRICES",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_dimensions", false)
) }}


-- RAW layer: Parse JSON and flatten CoinGecko latest snapshot token data array
-- The source JSON is an array of token objects, each containing pricing/market data
-- Flattens the array into rows, one per token
-- No business logic - just JSON parsing and flattening. All data is exposed as an audit trail.
-- Note: This is a point-in-time snapshot table, not a time-series. Each extraction represents
-- the current state of all tokens at the time of extraction.
--
-- PERFORMANCE NOTE:
--   - Source table is 500GB of JSON (13M rows)
--   - Materialized as incremental table (not view) to avoid parsing JSON on every query
--   - Only processes new extraction_date values for efficiency
--   - Bronze layer queries this pre-parsed table instead of parsing JSON repeatedly
--
-- INCREMENTAL PROCESSING:
--   - First Run (Full Refresh): Processes ALL extraction_date values from source
--   - Subsequent Runs (Incremental): Only processes rows where extraction_date > max(extraction_date) in existing table
--   - Unique Key: ["coingecko_id", "extraction_date"] - preserves historical snapshots (one row per token per extraction)
--   - Filter Location: Applied at source level (in parsed_json CTE) to avoid parsing JSON for historical extractions
--   - Merge Strategy: Uses unique_key to merge new rows, updating existing rows if they match
--   - Example: If source has extraction_date = '2025-01-10', only that date's snapshot is parsed and processed
--   - Note: This is a snapshot table (not time-series), so each extraction_date represents a point-in-time state
--
-- ⚠️ LIMITATION: Re-extractions of the same date are NOT picked up
--   - If source has extraction_date = '2025-01-10' re-extracted with updated data
--   - Filter: extraction_date > '2025-01-10' → Does NOT include re-extracted '2025-01-10'
--   - Result: Re-extracted data is NOT processed (original extraction_date remains in table)
--   - Workaround: Use full-refresh or manually delete rows for that extraction_date before re-running
--
-- LEGACY MAPPING:
--   - Maps to: Legacy realtime data source (no direct model, but used in macros)
--   - Used in: get_coingecko_price_with_latest.sql, get_coingecko_price_with_current_day.sql
--   - Source: PROD_LANDING.raw_coingecko_token_realtime_data
--   - Note: Legacy accessed this source directly in macros, not through a model

with parsed_json as (
    -- OPTIMIZATION: Filter at source level to only parse JSON for new extraction_dates
    -- This avoids parsing 500GB of JSON for all historical extractions on every run
    select
        extraction_date,
        parse_json(source_json) as data
    from {{ source("PROD_LANDING", "raw_coingecko_token_realtime_data") }}
    where
        -- Standard incremental filtering with lookback window for reprocessing recent data
        {% if not is_incremental() %}

        1=1

        {% else %}

        {{ build_date_cte_filter(date_column='extraction_date', lookback_days=lookback_days) }}

        {% endif %}
        -- Test mode protection: avoid processing 7.8GB of historical JSON during test builds
        and {{ test_mode_filter('extraction_date', lookback_days=lookback_days) }}
)

select
    extraction_date,
    value:"id"::string as coingecko_id, -- very light rename
    value:"symbol"::string as symbol,
    value:"name"::string as name,
    value:"image"::string as image,
    value:"current_price"::float as current_price,
    value:"market_cap"::float as market_cap,
    value:"market_cap_rank"::int as market_cap_rank,
    value:"fully_diluted_valuation"::float as fully_diluted_valuation,
    value:"total_volume"::float as total_volume,
    value:"high_24h"::float as high_24h,
    value:"low_24h"::float as low_24h,
    value:"price_change_24h"::float as price_change_24h,
    value:"price_change_percentage_24h"::float as price_change_percentage_24h,
    value:"market_cap_change_24h"::float as market_cap_change_24h,
    value:"market_cap_change_percentage_24h"::float as market_cap_change_percentage_24h,
    value:"circulating_supply"::float as circulating_supply,
    value:"total_supply"::float as total_supply,
    value:"max_supply"::float as max_supply,
    value:"ath"::float as ath,
    value:"ath_change_percentage"::float as ath_change_percentage,
    value:"ath_date"::timestamp_ntz as ath_date,
    value:"atl"::float as atl,
    value:"atl_change_percentage"::float as atl_change_percentage,
    value:"atl_date"::timestamp_ntz as atl_date,
    value:"last_updated"::timestamp_ntz as last_updated
from parsed_json,
    lateral flatten(input => data) f
    
-- DEDUPLICATION: Keep only the most recent record per (coingecko_id, extraction_date)
-- This handles cases where the source JSON array contains duplicate tokens
-- Orders by last_updated DESC to keep the latest version if duplicates exist
qualify row_number() over (
    partition by extraction_date, value:"id"::string
    order by value:"last_updated"::timestamp_ntz desc nulls last
) = 1

-- -- NOTE: return here to discuss deduplication and the presence of duplicates in true returned json data
-- -- Query 2: Parse JSON and check for duplicates within each extraction_date
--   -- This mimics exactly what raw_coingecko_metrics_snapshots does
--   WITH parsed_json AS (
--       SELECT
--           extraction_date,
--           PARSE_JSON(source_json) as data
--       FROM LANDING_DATABASE.PROD_LANDING.raw_coingecko_token_realtime_data
--       WHERE extraction_date >= CURRENT_DATE - 60
--   ),

--   flattened AS (
--       SELECT
--           extraction_date,
--           value:"id"::string as coingecko_id,
--           value:"symbol"::string as symbol,
--           value:"current_price"::float as current_price,
--           value:"last_updated"::timestamp_ntz as last_updated
--       FROM parsed_json,
--           LATERAL FLATTEN(input => data) f
--   )

--   -- Find duplicates: same extraction_date + coingecko_id appearing multiple times
--   SELECT
--       extraction_date,
--       coingecko_id,
--       COUNT(*) as duplicate_count,
--       LISTAGG(DISTINCT symbol, ', ') as symbols,
--       LISTAGG(DISTINCT current_price::varchar, ', ') as prices,
--       MIN(last_updated) as earliest_last_updated,
--       MAX(last_updated) as latest_last_updated
--   FROM flattened
--   GROUP BY extraction_date, coingecko_id
--   HAVING COUNT(*) > 1
--   ORDER BY duplicate_count DESC, extraction_date DESC
--   LIMIT 100;

