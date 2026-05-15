{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="coingecko_token_volumes",
    materialized="incremental",
    unique_key=["coingecko_id", "timestamp_ms", "extraction_date"],
    incremental_strategy="merge",
    cluster_by=["extraction_date", "coingecko_id"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="RAW",
    schema="COINGECKO_TOKEN_PRICES",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_coingecko", false)
) }}


-- RAW layer: Parse JSON and flatten total_volumes array
-- Extracts coingecko_id from source_url and flattens total_volumes array: [timestamp_ms, volume_usd]
-- No business logic - just JSON parsing and flattening. All data is exposed as an audit trail.
--
-- PERFORMANCE NOTE:
--   - Source table is 280GB of JSON (13M rows)
--   - Materialized as incremental table (not view) to avoid parsing JSON on every query
--   - Only processes new extraction_date values for efficiency
--   - Bronze layer queries this pre-parsed table instead of parsing JSON repeatedly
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
--   - CTE: coin_data (lines 6-18) - extracts coingecko_id and parses JSON
--   - CTE: total_volumes (lines 70-79) - flattens data:total_volumes array
--   - Source: PROD_LANDING.raw_coingecko_token_data

with parsed_json as (
    -- Legacy: fact_coingecko_token.sql coin_data CTE (lines 6-18)
    -- OPTIMIZATION: Filter at source level to only parse JSON for new extraction_dates
    -- This avoids parsing 280GB of JSON for all historical extractions on every run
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
    from {{ source("PROD_LANDING", "raw_coingecko_token_data") }}
        where {{ build_date_cte_filter(date_column='extraction_date', lookback_days=lookback_days) }}
)

-- Legacy: fact_coingecko_token.sql total_volumes CTE (lines 70-79) - lateral flatten of data:total_volumes
-- Dedup by (coingecko_id, timestamp_ms, extraction_date): CoinGecko's market_chart API
-- occasionally returns duplicate timestamps in the total_volumes array (e.g., fungi 2026-05-13),
-- which violates the declared unique_key and trips Snowflake MERGE 42P18. Keep the last
-- entry by array index — represents CoinGecko's most-recent value for the timestamp.
select
    coingecko_id,
    value[0]::number as timestamp_ms,
    value[1]::float as volume_usd,
    extraction_date
from parsed_json,
    lateral flatten(input => json:total_volumes) f
qualify row_number() over (
    partition by coingecko_id, value[0]::number, extraction_date
    order by f.index desc
) = 1

