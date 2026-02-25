{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="coingecko_latest_metrics",
    materialized="incremental",
    unique_key=["coingecko_id", "extraction_date"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'extraction_date')
    ],
    cluster_by=["extraction_date", "coingecko_id"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="BRONZE",
    schema="COINGECKO_TOKEN_PRICES",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_dimensions", false),
    group="dimensions"
) }}

-- Bronze layer: Filter CoinGecko latest snapshot token data from raw
-- Applies business logic: date filtering, data quality filters, column selection
-- 
-- This processes a point-in-time snapshot table (not time-series) where extraction_date represents
-- when a batch of CoinGecko data was delivered. Each extraction_date represents a point-in-time state.
-- Deduplication logic is handled in bronze_coingecko_latest_metrics_deduplicated (next step in Bronze layer).
--
-- LEGACY MAPPING:
--   - Maps to: Legacy realtime data filtering (no direct model, but used in macros)
--   - Used in: get_coingecko_price_with_latest.sql, get_coingecko_price_with_current_day.sql
--   - Legacy accessed: fact_coingecko_token_realtime_data directly in macros
--   - EXACT REPLICATION: Legacy filtered by extraction_date > DATEADD('day', -1, SYSDATE()) (strict >)
--
-- ⚠️ TIMING DELTA WARNING:
--   - Both Legacy and NextGen use MAX(extraction_date) to select latest extraction
--   - With thousands of records per day and continuous extractions, they will capture DIFFERENT extractions
--   - Unless run at the exact same time, Legacy and NextGen will have different prices for recent dates
--   - This is expected behavior - validation should account for timing differences
--
-- INCREMENTAL PROCESSING:
--   - Gets max(extraction_date) from RAW table and filters to extraction_date = max(extraction_date)
--   - Date filter: extraction_date > dateadd('day', -1, sysdate()) (strict >, matches legacy, excludes exactly 24h ago)
--   - Only processes extractions from last 24 hours (yesterday and today) - latest snapshot data is only relevant for recent extractions
--   - Filters out existing (coingecko_id, extraction_date) pairs from Bronze table during incremental runs
--   - Unique Key: ["coingecko_id", "extraction_date"] - preserves historical snapshots (one row per token per extraction)
--   - Merge Strategy: Uses unique_key to merge new rows, updating existing rows if they match

with max_extraction as (
    select max(extraction_date) as max_date
    from {{ ref("raw_coingecko_metrics_snapshots") }}
),

snapshot_data as (
    select
        extraction_date,
        extraction_date::date as date,
        lower(coingecko_id) as coingecko_id,
        symbol,
        name,
        image,
        current_price,
        market_cap,
        market_cap_rank,
        fully_diluted_valuation,
        total_volume,
        high_24h,
        low_24h,
        price_change_24h,
        price_change_percentage_24h,
        market_cap_change_24h,
        market_cap_change_percentage_24h,
        circulating_supply,
        total_supply,
        max_supply,
        ath,
        ath_change_percentage,
        ath_date,
        atl,
        atl_change_percentage,
        atl_date,
        last_updated
    from {{ ref("raw_coingecko_metrics_snapshots") }}
    where
        -- Legacy: fact_coingecko_token_realtime_data.sql lines 7-10
        -- EXACT REPLICATION: extraction_date > DATEADD('day', -1, SYSDATE())
        -- This uses strict greater than (>) to match legacy behavior exactly
        -- Note: Legacy uses > (not >=) which excludes extractions from exactly 24 hours ago
        extraction_date > dateadd('day', -1, sysdate())
        and extraction_date = (select max_date from max_extraction)
        -- Data quality filters: filter out invalid rows
        and coingecko_id is not null
        and coingecko_id <> ''
        and current_price is not null
)

select
    extraction_date,
    date,
    coingecko_id,
    symbol,
    name,
    image,
    current_price,
    market_cap,
    market_cap_rank,
    fully_diluted_valuation,
    total_volume,
    high_24h,
    low_24h,
    price_change_24h,
    price_change_percentage_24h,
    market_cap_change_24h,
    market_cap_change_percentage_24h,
    circulating_supply,
    total_supply,
    max_supply,
    ath,
    ath_change_percentage,
    ath_date,
    atl,
    atl_change_percentage,
    atl_date,
    last_updated,
    -- Metadata columns for debugging and lineage tracking (standardized order)
    -- extraction_date already selected above (line 91) - The actual extraction_date used (for debugging timing deltas)
    date_part('epoch_millisecond', last_updated) as coingecko_timestamp_ms,  -- Convert CoinGecko's last_updated timestamp to milliseconds (unified with time-series data)
    'coingecko' as source_system,
    'raw_coingecko_metrics_snapshots' as source_table,
    current_timestamp::timestamp_ntz as row_created_at
from snapshot_data
{% if is_incremental() %}
    where (coingecko_id, extraction_date) not in (
        select coingecko_id, extraction_date from {{ this }}
    )
{% endif %}

