-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="coingecko_token_unified",
    materialized="incremental",
    unique_key=["coingecko_id", "date"],
    incremental_strategy="merge",
    cluster_by=["date", "coingecko_id"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="SILVER",
    schema="COINGECKO_TOKEN_PRICES",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_dimensions", false)
) }}

-- Silver layer: Combine historical and latest snapshot pricing sources (by coingecko_id only)
-- 
-- This model creates unified pricing by (coingecko_id, date) BEFORE chain expansion.
-- It's used for:
--   1. Creating dim_daily_token_prices_by_id (coingecko_id-level lookups)
--   2. Feeding into silver_coingecko_token_unified_by_chain (chain expansion)
--
-- Why separate from chain expansion?
--   - Enables coingecko_id-level lookups without chain context
--   - Replaces get_coingecko_price_with_latest(coingecko_id) macro
--   - Provides clean, deduplicated pricing by token (not by chain)
--
-- LEGACY MAPPING:
--   - Maps to: get_coingecko_price_with_latest.sql macro (entire macro, lines 1-11)
--   - Historical: get_coingecko_price_with_latest.sql lines 2-6 - from fact_coingecko_token_date_adjusted_gold
--   - Latest snapshot: get_coingecko_price_with_latest.sql lines 7-10 - from fact_coingecko_token_realtime_data
--   - Also maps to: get_coingecko_price_with_current_day.sql (adds today's price, lines 14-28)
--   - Also maps to: get_multiple_coingecko_price_with_latest_by_ids.sql (multiple tokens, lines 30-58)
--   - Legacy output: (date, price) or (date, price, coingecko_id) - no chain information
--
-- INCREMENTAL PROCESSING:
--   - Combines historical prices (from bronze_date_adjusted, dates < yesterday) and latest snapshot prices (yesterday + today)
--   - Deduplicates using UNION (matches legacy) and max(price) grouped by (coingecko_id, date) - if multiple prices exist, takes max
--   - Filters out existing (coingecko_id, date) pairs from Silver table during incremental runs
--   - Unique Key: ["coingecko_id", "date"] - preserves all historical dates
--   - Merge Strategy: Uses unique_key to merge new rows, updating existing rows if they match
--   - Rationale: Historical prices come from date-adjusted bronze table, latest prices come from deduplicated bronze snapshot table.
--     Latest snapshot deduplication is handled in Bronze layer (bronze_coingecko_latest_metrics_deduplicated) per layer rules

with historical_prices as (
    -- Legacy: get_coingecko_price_with_latest.sql lines 2-6
    -- Historical prices (up to day before yesterday) - from bronze (date-adjusted)
    -- Note: Price is by coingecko_id only - no chain information at this stage
    -- EXCLUDE yesterday because it might conflict with latest snapshot
    -- Legacy uses: date < dateadd(day, -1, to_date(sysdate())) which excludes yesterday
    select 
        date,
        coingecko_id,
        shifted_token_price_usd as price,
        -- Propagate metadata columns from bronze_date_adjusted
        extraction_date,
        coingecko_timestamp_ms,  -- Historical time-series data has timestamp_ms
        source_system,
        source_table,
        row_created_at,
        row_updated_at
    from {{ ref("bronze_coingecko_historical_metrics_date_adjusted") }}
    -- Legacy: get_coingecko_price_with_latest.sql line 6 - date < dateadd(day, -1, to_date(sysdate()))
    -- This excludes yesterday (ex: 2025-12-07 on 2025-12-08) to avoid conflicts with latest snapshot
    where date < dateadd(day, -1, to_date(sysdate()))
),

latest_snapshot_prices as (
    -- Legacy: get_coingecko_price_with_latest.sql lines 7-10 (yesterday only)
    -- Legacy: get_coingecko_price_with_current_day.sql lines 21-23 (yesterday) + lines 24-27 (today)
    -- Latest snapshot prices (yesterday + today)
    -- Note: Date assignment is handled in Bronze layer (bronze_coingecko_prices_yesterday/today)
    -- Silver just combines the two tables - light logic per layer rules
    select
        date,
        coingecko_id,
        price,
        -- Propagate metadata columns from bronze snapshot tables
        extraction_date,
        coingecko_timestamp_ms,  -- Latest snapshot has timestamp_ms (converted from last_updated)
        source_system,
        source_table,
        row_created_at,
        row_updated_at
    from {{ ref("bronze_coingecko_prices_yesterday") }}

    union all

    select
        date,
        coingecko_id,
        price,
        -- Propagate metadata columns from bronze snapshot tables
        extraction_date,
        coingecko_timestamp_ms,  -- Latest snapshot has timestamp_ms (converted from last_updated)
        source_system,
        source_table,
        row_created_at,
        row_updated_at
    from {{ ref("bronze_coingecko_prices_today") }}
),

override_prices as (
    -- Manual price overrides for (coingecko_id, date) pairs CoinGecko doesn't cover
    -- (e.g., Ethereum 2015-07-29 genesis, before the CoinGecko feed existed).
    -- See: coingecko_price_overrides_seed.csv
    -- Dedup via max(price) in the final SELECT handles any future overlap with CoinGecko.
    select
        date,
        coingecko_id,
        price,
        current_date as extraction_date,
        null::number(38,0) as coingecko_timestamp_ms,
        'override_seed' as source_system,
        source as source_table,
        current_timestamp::timestamp_ntz as row_created_at,
        current_timestamp::timestamp_ntz as row_updated_at
    from {{ ref("coingecko_price_overrides_seed") }}
),

all_prices as (
    -- Legacy: get_coingecko_price_with_latest.sql line 7 - UNION of historical + latest
    -- Legacy: get_coingecko_price_with_current_day.sql line 20 - UNION of historical + yesterday + today
    -- Legacy uses UNION (not UNION ALL) which automatically deduplicates
    -- EXACT REPLICATION: Use UNION to match legacy behavior
    -- Override rows UNION'd in alongside so they flow to both by_id and by_chain gold tables.
    select * from historical_prices
    union
    select * from latest_snapshot_prices
    union
    select * from override_prices
)

-- Legacy: get_multiple_coingecko_price_with_latest.sql lines 83-90 - deduplication with max()
-- Legacy uses UNION which deduplicates, but also uses max() in final SELECT for safety
-- EXACT REPLICATION: Use same pattern as legacy
-- Deduplicate: If multiple prices exist for same (coingecko_id, date), take max
-- This creates clean, unified pricing by coingecko_id (no chain expansion yet)
--
-- Output: One row per (coingecko_id, date) with unified price
-- Used by:
--   1. dim_daily_token_prices_by_id (Gold) - for coingecko_id-level lookups
--   2. silver_coingecko_token_unified_by_chain (Silver) - for chain expansion
select 
    coingecko_id,
    date,
    max(price) as price,
    -- Metadata columns for debugging and lineage tracking (standardized order)
    -- Use MAX() for consistency (should be same across sources for same date)
    max(extraction_date) as extraction_date,  -- Most recent extraction_date
    max(coingecko_timestamp_ms) as coingecko_timestamp_ms,  -- Most recent timestamp_ms (unified from both historical and latest snapshot)
    max(source_system) as source_system,
    max(source_table) as source_table,
    current_timestamp::timestamp_ntz as row_created_at,  -- Fresh timestamp when row is created in this table
    current_timestamp::timestamp_ntz as row_updated_at  -- When this row was last updated in this table
from all_prices
{% if is_incremental() %}
    where (coingecko_id, date) not in (
        select coingecko_id, date from {{ this }}
    )
{% endif %}
group by coingecko_id, date

