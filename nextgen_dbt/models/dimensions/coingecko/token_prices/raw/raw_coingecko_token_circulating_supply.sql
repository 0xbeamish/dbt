{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="coingecko_token_circulating_supply",
    materialized="incremental",
    unique_key=["coingecko_id", "timestamp_ms", "extraction_date"],
    incremental_strategy="merge",
    snowflake_warehouse="NEXT_GEN_XL",
    database="RAW",
    schema="COINGECKO_TOKEN_PRICES",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_coingecko", false)
) }}


-- NOTE: cluster_by disabled for initial load - sorting 1B+ rows after lateral flatten causes massive spilling (9TB+)
-- After initial load completes, add clustering manually:
-- ALTER TABLE RAW.COINGECKO_TOKEN_PRICES.raw_coingecko_token_circulating_supply CLUSTER BY (extraction_date, coingecko_id);

-- RAW layer: Unpack JSON and flatten circulating_supply array
-- Extracts coingecko_id and flattens circulating_supply array into rows
-- One row per (token, date) combination
-- No business logic - just JSON parsing and flattening
--
-- PERFORMANCE NOTE:
--   - Source table is 7.8GB of JSON (3.5M rows)
--   - Materialized as incremental table (not view) to avoid parsing JSON on every query
--   - Only processes new extraction_date values for efficiency
--   - Bronze layer queries this pre-parsed table instead of parsing JSON repeatedly
--   - OPTIMIZATION: Extracts coingecko_id from source_url (fast) before parsing JSON (matches other models)
--   - CLUSTERING: cluster_by disabled for initial load to avoid sorting 1B+ rows. Add manually after load:
--     ALTER TABLE RAW.COINGECKO_TOKEN_PRICES.raw_coingecko_token_circulating_supply CLUSTER BY (extraction_date, coingecko_id);
--
-- INCREMENTAL PROCESSING:
--   - First Run (Full Refresh): Processes ALL extraction_date values from source
--   - Subsequent Runs (Incremental): Only processes rows where extraction_date > max(extraction_date) in existing table
--   - Unique Key: ["coingecko_id", "timestamp_ms", "extraction_date"] - preserves historical snapshots
--   - Filter Location: Applied at source level (in parsed_json CTE) to avoid parsing JSON for historical extractions
--   - Merge Strategy: Uses unique_key to merge new rows, updating existing rows if they match
--   - Example: If source has extraction_date = '2025-01-10', only that date's data is parsed and processed
--
-- ⚠️ LIMITATION: Re-extractions of the same date are NOT picked up
--   - If source has extraction_date = '2025-01-10' re-extracted with updated data
--   - Filter: extraction_date > '2025-01-10' → Does NOT include re-extracted '2025-01-10'
--   - Result: Re-extracted data is NOT processed (original extraction_date remains in table)
--   - Workaround: Use full-refresh or manually delete rows for that extraction_date before re-running
--
-- LEGACY MAPPING:
--   - Maps to: fact_coingecko_token.sql
--   - CTE: circulating_supply_data (lines 24-28) - parses JSON from source
--   - CTE: circulating_supply (lines 30-39) - flattens data:circulating_supply array
--   - Source: PROD_LANDING.raw_coingecko_token_historical_circulating_supply

with parsed_json as (
    -- Legacy: fact_coingecko_token.sql circulating_supply_data CTE (lines 24-28)
    -- OPTIMIZATION: Extract coingecko_id from source_url (fast) before parsing JSON
    -- This matches the structure of other models (prices, market_caps, volumes) for consistency and performance
    -- Filter at source level to only parse JSON for new extraction_dates
    -- This avoids parsing 7.8GB of JSON for all historical extractions on every run
    select
        regexp_substr(
            source_url,
            'https://pro-api.coingecko.com/api/v3/coins/([^/]*)',
            1,
            1,
            'e',
            1
        ) as coingecko_id,
        parse_json(source_json) as json,
        extraction_date
    from {{ source("PROD_LANDING", "raw_coingecko_token_historical_circulating_supply") }}
        where {{ build_date_cte_filter(date_column='extraction_date', lookback_days=lookback_days) }}
)

-- Legacy: fact_coingecko_token.sql circulating_supply CTE (lines 30-39) - lateral flatten of data:circulating_supply
-- Dedup by (coingecko_id, timestamp_ms, extraction_date): CoinGecko's market_chart API
-- occasionally returns duplicate timestamps in the circulating_supply array, which violates
-- the declared unique_key and trips Snowflake MERGE 42P18. Keep the last entry by array index
-- — represents CoinGecko's most-recent value for the timestamp. (Matches the sibling
-- prices / market_caps / total_volumes models — PR #4669 added the dedup there but omitted
-- this model.)
select
    coingecko_id,
    value[0]::number as timestamp_ms,  -- Unix timestamp in milliseconds
    value[1]::float as circulating_supply,
    extraction_date
from parsed_json,
    lateral flatten(input => json:circulating_supply) f
-- Note: No filtering in RAW - expose all data as audit trail
-- Data quality filters (nulls, empty strings) handled in BRONZE layer
-- Legacy note: Legacy filtered by existing tokens in gold table (lines 41-46), but that creates circular dependency
qualify row_number() over (
    partition by coingecko_id, value[0]::number, extraction_date
    order by f.index desc
) = 1

