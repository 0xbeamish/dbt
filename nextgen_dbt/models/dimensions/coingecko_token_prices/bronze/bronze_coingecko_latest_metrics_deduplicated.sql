{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="coingecko_latest_metrics_deduplicated",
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

-- Bronze layer: Deduplicate CoinGecko latest snapshot token data
-- Handles deduplication logic: groups by coingecko_id and applies aggregation functions
-- This is business logic (data quality fix) and belongs in Bronze per layer rules
-- Matches legacy fact_coingecko_token_realtime_data logic
--
-- LEGACY MAPPING:
--   - Maps to: Legacy fact_coingecko_token_realtime_data (no direct model file, but referenced in macros)
--   - Used in: get_coingecko_price_with_latest.sql, get_coingecko_price_with_current_day.sql
--   - Legacy: Accessed fact_coingecko_token_realtime_data table directly in macros
--   - Note: Legacy table had deduplication logic, this model replicates that logic
--
-- INCREMENTAL PROCESSING:
--   - Groups bronze snapshot data by coingecko_id and applies aggregation functions (MAX for categorical, AVG for numeric)
--   - Deduplicates to ensure one row per coingecko_id (handles cases where CoinGecko returns duplicate tokens)
--   - Filters out existing (coingecko_id, date) pairs from Bronze table during incremental runs
--   - Unique Key: ["coingecko_id", "date"] - preserves historical snapshots (one row per token per date)
--   - Merge Strategy: Uses unique_key to merge new rows, updating existing rows if they match
--   - Important: This is a snapshot table (not time-series), so each date represents a point-in-time state
--   - Rationale: Deduplication is business logic (data quality fix) and belongs in Bronze per layer rules
--
-- DEDUPLICATION NECESSITY:
-- Analysis of raw snapshot data on 2025-12-09 (see: agents/diagnostics/check_snapshot_duplicates_summary.sql) shows:
--   - 1,270 duplicate groups (tokens with duplicates in a single extraction)
--   - 3,031 total duplicate rows (avg 2.4 duplicates per token)
--   - Max 5 duplicates for a single token
--   - 0 groups with price variance > 1% (very low variance)
--   - 23 groups with different last_updated timestamps (timing differences)
--   - 0 groups with different extraction_dates (expected since filtered to max extraction_date)
--
-- CONCLUSION: Deduplication is necessary. CoinGecko API returns duplicate coingecko_ids for the same token
-- within a single extraction. These duplicates are nearly identical (same extraction_date, same or very similar
-- timestamps, identical or near-identical prices), suggesting they are reprints of the same token data rather
-- than distinct entities.
--
-- DEDUPLICATION APPROACH:
-- We handle duplicates by grouping by coingecko_id and applying aggregation functions:
--
-- **MAX() for categorical/date fields:**
--   - date, symbol, name, image, ath_date, atl_date, last_updated
--   - Rationale: These values should be identical across duplicates. MAX() is used for consistency.
--
-- **AVG() for numeric/metric fields:**
--   - current_price, market_cap, market_cap_rank, volumes, supplies, price changes, etc.
--   - Rationale: Price variance is very low (<0.22% max observed), so averaging is safe and provides a stable,
--     representative value. This is acceptable because:
--     - Price variations are minimal within the same extraction window (max 0.22% variance observed)
--     - 0 groups have price variance > 1% (very low variance across all duplicates)
--     - The alternative (taking first/last) could introduce bias based on extraction order
--     - Averaging smooths out any minor timing differences within the same extraction
--
-- **COALESCE() for calculated fields:**
--   - fully_diluted_valuation: Uses calculated value (price * supply) if available, falls back to API value
--   - Rationale: Calculated value is preferred when supply data is available (more accurate)
--
-- **RISK ASSESSMENT:**
--   - Low Risk: If duplicates represent fundamentally different tokens (e.g., different chains), averaging
--     would produce incorrect results. However, CoinGecko's API structure and observed data patterns suggest
--     duplicates are reprints of the same token, not distinct entities.
--   - Low Risk: If there is high variance across metrics for the same token, averaging would produce incorrect
--     results. However, observed variance is very low (<0.22% max), so this risk is minimal.
--   - Mitigation: For the groups with different last_updated timestamps, averaging still produces stable
--     results due to low variance. Alternative approach (V2: window function to select most recent row) is
--     available in bronze_coingecko_latest_metrics_deduplicated_v2 for comparison.
--
-- **VALIDATION RESULTS (2025-12-09):**
-- Comparison of V1 (AVG/MAX) vs V2 (most recent row) shows:
--   - 16,205 total tokens in both approaches (100% overlap)
--   - 0 tokens with different row selection (V1 and V2 select same source rows)
--   - 47 tokens with price differences (0.29% of total) - V1 averages duplicates, V2 uses single row
--   - Price differences are minimal: max 0.11%, avg 0.000031%
--   - Only 3 tokens have >0.1% price difference, 0 tokens have >1% difference
--   - 0 tokens with market cap differences
--
-- CONCLUSION: V1 and V2 select the same source rows, but V1 averages duplicates while V2 uses a single row value.
-- The resulting price differences are negligible (<0.11% max), validating that averaging is safe and appropriate.
-- The averaging approach (V1) provides slightly more stable values by smoothing minor variations across duplicates.

with bronze_data as (
    select
        date,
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
        last_updated,
        -- Propagate metadata columns from upstream
        source_system,
        source_table,
        row_created_at,
        extraction_date,
        coingecko_timestamp_ms
    from {{ ref("bronze_coingecko_latest_metrics") }}
),

-- CoinGecko returns duplicate coingecko_ids for some tokens, so we group by coingecko_id to remove duplicates
-- See DEDUPLICATION ASSUMPTIONS above for rationale on MAX() vs AVG() usage
grouped_data as (
    select
        max(date) as date,
        coingecko_id,
        max(symbol) as token_symbol,
        max(name) as token_name,
        max(image) as token_image,
        avg(current_price) as token_current_price,
        avg(market_cap) as token_market_cap,
        avg(market_cap_rank) as token_market_cap_rank,
        avg(fully_diluted_valuation) as token_fully_diluted_valuation,
        avg(total_volume) as token_total_volume,
        avg(high_24h) as token_high_24h,
        avg(low_24h) as token_low_24h,
        avg(price_change_24h) as token_price_change_24h,
        avg(price_change_percentage_24h) as token_price_change_percentage_24h,
        avg(market_cap_change_24h) as token_market_cap_change_24h,
        avg(market_cap_change_percentage_24h) as token_market_cap_change_percentage_24h,
        avg(circulating_supply) as token_circulating_supply,
        avg(total_supply) as token_total_supply,
        avg(max_supply) as token_max_supply,
        avg(ath) as token_ath,
        avg(ath_change_percentage) as token_ath_change_percentage,
        max(ath_date) as token_ath_date,
        avg(atl) as token_atl,
        avg(atl_change_percentage) as token_atl_change_percentage,
        max(atl_date) as token_atl_date,
        max(last_updated) as token_last_updated,
        -- Propagate metadata: use MAX() for consistency (should be same across duplicates)
        max(source_system) as source_system,
        max(source_table) as source_table,
        max(row_created_at) as row_created_at,  -- Use MAX to get most recent
        max(extraction_date) as extraction_date,  -- Use MAX to get most recent extraction
        max(coingecko_timestamp_ms) as coingecko_timestamp_ms  -- Use MAX to get most recent CoinGecko timestamp (in milliseconds)
    from bronze_data
    group by coingecko_id
)

select 
    date,
    coingecko_id,
    token_symbol,
    token_name,
    token_image,
    token_current_price,
    token_market_cap,
    token_market_cap_rank,
    -- Calculate fully_diluted_valuation: prefer calculated value (price * supply) over API value
    -- This provides more accurate FDV when supply data is available
    coalesce(
        token_current_price * token_max_supply, 
        token_current_price * token_total_supply, 
        token_fully_diluted_valuation
    ) as token_fully_diluted_valuation,
    token_total_volume,
    token_high_24h,
    token_low_24h,
    token_price_change_24h,
    token_price_change_percentage_24h,
    token_market_cap_change_24h,
    token_market_cap_change_percentage_24h,
    token_circulating_supply,
    token_total_supply,
    token_max_supply,
    token_ath,
    token_ath_change_percentage,
    token_ath_date,
    token_atl,
    token_atl_change_percentage,
    token_atl_date,
    token_last_updated,
    -- Metadata columns for debugging and lineage tracking (standardized order)
    extraction_date,  -- The actual extraction_date used (for debugging timing deltas)
    coingecko_timestamp_ms,  -- CoinGecko's timestamp in milliseconds (converted from last_updated)
    source_system,
    source_table,
    row_created_at,
    current_timestamp::timestamp_ntz as row_updated_at  -- When this row was last updated in this table
from grouped_data
{% if is_incremental() %}
    where (coingecko_id, date) not in (
        select coingecko_id, date from {{ this }}
    )
{% endif %}
order by token_market_cap_rank asc

