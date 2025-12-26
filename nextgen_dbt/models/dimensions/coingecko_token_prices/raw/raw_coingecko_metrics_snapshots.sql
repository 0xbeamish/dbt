{{ config(
    alias="coingecko_metrics_snapshots",
    materialized="incremental",
    unique_key=["coingecko_id", "extraction_date"],
    incremental_strategy="merge",
    cluster_by=["extraction_date", "coingecko_id"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="RAW",
    schema="COINGECKO_TOKEN_PRICES",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_protected", false)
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
    {% if is_incremental() %}
        where extraction_date > (select max(extraction_date) from {{ this }})
    {% endif %}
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

