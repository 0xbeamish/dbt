{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="chain_contract_addresses_coingecko",
    materialized="incremental",
    unique_key=["coingecko_token_id", "chain_raw", "contract_address", "extraction_date"],
    incremental_strategy="merge",
    cluster_by=["extraction_date"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="RAW",
    schema="COINGECKO_TOKEN_CONTRACTS",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_coingecko", false)
) }}

-- RAW layer: Unpack JSON and flatten detail_platforms
-- Extracts top-level fields (id, symbol) and flattens detail_platforms into rows
-- One row per (token, chain) combination
-- No business logic - just JSON parsing and flattening
--
-- PERFORMANCE NOTE:
--   - Source table is 14GB of JSON (1.8M rows)
--   - Materialized as incremental table (not view) to avoid parsing JSON on every query
--   - Only processes new extraction_date values for efficiency
--   - Bronze layer queries this pre-parsed table instead of parsing JSON repeatedly
--   - Clustered by extraction_date: Optimizes incremental filter (extraction_date > max) and bronze max() queries
--   - Bronze layer always queries latest extraction_date = max(extraction_date), so single-date clustering is optimal
--
-- INCREMENTAL PROCESSING:
--   - First Run (Full Refresh): Processes ALL extraction_date values from source
--   - Subsequent Runs (Incremental): Only processes rows where extraction_date > max(extraction_date) in existing table
--   - Unique Key: ["coingecko_token_id", "chain_raw", "contract_address", "extraction_date"] - preserves historical snapshots
--   - Filter Location: Applied at source level (in parsed_json CTE) to avoid parsing JSON for historical extractions
--   - Merge Strategy: Uses unique_key to merge new rows, updating existing rows if they match
--
-- ⚠️ LIMITATION: Re-extractions of the same date are NOT picked up
--   - If source has extraction_date = '2025-01-10' re-extracted with updated data
--   - Filter: extraction_date > '2025-01-10' → Does NOT include re-extracted '2025-01-10'
--   - Result: Re-extracted data is NOT processed (original extraction_date remains in table)
--   - Workaround: Use full-refresh or manually delete rows for that extraction_date before re-running
--
-- LEGACY MAPPING:
--   - Maps to: dim_coingecko_token_map.sql
--   - CTE: token_metadata (lines 7-27) - parses JSON and flattens detail_platforms
--   - Source: PROD_LANDING.raw_coingecko_token_metadata
--   - NextGen: No filtering in RAW - all data exposed as audit trail

with parsed_json as (
    -- Filter at source level to only parse JSON for new extraction_dates
    -- This avoids parsing 14GB of JSON for all historical extractions on every run
    select
        parse_json(source_json) as json,
        extraction_date
    from {{ source("PROD_LANDING", "raw_coingecko_token_metadata") }}
    {% if is_incremental() %}
        where extraction_date > (select max(extraction_date) from {{ this }})
    {% endif %}
),

flattened_platforms as (
    select
        json,
        json:id::string as coingecko_token_id,
        json:symbol::string as symbol,
        f.key::string as chain_raw,  -- Raw chain name from CoinGecko (e.g., "binance-smart-chain")
        f.value:contract_address::string as contract_address,
        f.value:decimal_place::number as decimals,
        extraction_date
    from parsed_json,
        lateral flatten(input => json:detail_platforms) f
)

select
    coingecko_token_id,
    symbol,
    chain_raw,
    contract_address,
    decimals,
    json,
    extraction_date
from flattened_platforms

