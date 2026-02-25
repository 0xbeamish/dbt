{{ config(
    alias="coingecko_latest_metrics_deduplicated_v2",
    materialized="table",
    cluster_by=["date", "coingecko_id"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="BRONZE",
    schema="COINGECKO_TOKEN_PRICES",
    tags=["protect_from_full_refresh_dimensions"],
    full_refresh=var("allow_full_refresh_dimensions", false),
    enabled=false,
    group="dimensions"
) }}

-- Bronze layer: Deduplicate CoinGecko latest snapshot token data (V2 - Window Function Approach)
-- 
-- V2 APPROACH: Uses ROW_NUMBER() window function to select the MOST RECENT row per coingecko_id
-- instead of averaging across duplicates. This approach preserves original values and explicitly
-- selects the most recent data point based on timestamps.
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
-- V2 APPROACH RATIONALE:
-- This approach uses ROW_NUMBER() window function to select the most recent row per coingecko_id based on
-- explicit ordering criteria. This is preferred when:
-- 1. Preserving original values is important (no synthetic averages)
-- 2. Most recent data point is preferred over averaged values
-- 3. Explicit row selection logic is desired for auditability
-- 4. Timing differences exist (23 groups have different last_updated timestamps)
--
-- Advantages over V1 (AVG/MAX aggregation):
-- - Preserves original values instead of creating synthetic averages
-- - More explicit about which row is selected (auditable)
-- - Better handles timing differences by selecting most recent timestamp
-- - Avoids any risk of averaging metrics that may have variance (even if low)
-- - Window functions are more transparent about selection logic
--
-- Trade-offs vs V1:
-- - V1: Smooths out minor variations via averaging (may be desirable for stability)
-- - V2: Uses exact values from one row (may introduce minor variance if that row differs)
-- - V1: Simpler aggregation logic
-- - V2: More explicit selection criteria (better for debugging)
--
-- COMPARISON WITH V1:
-- - V1: Groups by coingecko_id and uses AVG() for numeric fields, MAX() for categorical
--   - Rationale: Price variance is very low (<0.22% max), so averaging is safe
--   - Produces: Synthetic averaged values
-- - V2: Uses ROW_NUMBER() to pick the most recent row (by extraction_date DESC, last_updated DESC)
--   - Rationale: Most recent data point is preferred, preserves original values
--   - Produces: Original values from the most recent row
--
-- ORDERING LOGIC:
-- Rows are ranked within each (coingecko_id, date) partition using the following order:
-- 1. extraction_date DESC - Most recent extraction first (primary sort)
-- 2. last_updated DESC - Most recent CoinGecko update within same extraction (secondary sort)
-- 3. row_created_at DESC - Fallback to most recently processed row (tertiary sort)
--
-- This ensures that when duplicates exist with different timestamps, we select the most recent data point.
-- For the 23 groups with different last_updated timestamps, this approach explicitly selects the most recent
-- timestamp rather than averaging across them.
--
-- RISK ASSESSMENT:
-- - Low Risk: If the selected row has outlier values, those will be used. However, observed variance is
--   very low (<0.22% max), so this risk is minimal.
-- - Low Risk: If duplicates represent fundamentally different tokens (e.g., different chains), selecting
--   one row would still be incorrect. However, CoinGecko's API structure and observed data patterns suggest
--   duplicates are reprints of the same token, not distinct entities.
-- - Mitigation: Comparison query (agents/diagnostics/compare_deduplication_approaches.sql) can be used to
--   identify any significant differences between V1 and V2 approaches.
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
-- The resulting price differences are negligible (<0.11% max). V2 preserves exact values from the most recent row,
-- while V1 provides slightly more stable values by averaging minor variations. Both approaches are valid;
-- V2 is preferred when exact timestamp values are important, V1 when stability is preferred.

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

-- Use window function to select most recent row per coingecko_id
-- Order by extraction_date DESC, then last_updated DESC to get most recent data
ranked_data as (
    select
        *,
        ROW_NUMBER() OVER (
            PARTITION BY coingecko_id, date
            ORDER BY 
                extraction_date DESC,  -- Most recent extraction first
                last_updated DESC,    -- Most recent CoinGecko update within same extraction
                row_created_at DESC   -- Fallback to most recently processed row
        ) as rn
    from bronze_data
)

select 
    date,
    coingecko_id,
    symbol as token_symbol,
    name as token_name,
    image as token_image,
    current_price as token_current_price,
    market_cap as token_market_cap,
    market_cap_rank as token_market_cap_rank,
    -- Calculate fully_diluted_valuation: prefer calculated value (price * supply) over API value
    -- This provides more accurate FDV when supply data is available
    coalesce(
        current_price * max_supply, 
        current_price * total_supply, 
        fully_diluted_valuation
    ) as token_fully_diluted_valuation,
    total_volume as token_total_volume,
    high_24h as token_high_24h,
    low_24h as token_low_24h,
    price_change_24h as token_price_change_24h,
    price_change_percentage_24h as token_price_change_percentage_24h,
    market_cap_change_24h as token_market_cap_change_24h,
    market_cap_change_percentage_24h as token_market_cap_change_percentage_24h,
    circulating_supply as token_circulating_supply,
    total_supply as token_total_supply,
    max_supply as token_max_supply,
    ath as token_ath,
    ath_change_percentage as token_ath_change_percentage,
    ath_date as token_ath_date,
    atl as token_atl,
    atl_change_percentage as token_atl_change_percentage,
    atl_date as token_atl_date,
    last_updated as token_last_updated,
    -- Metadata columns for debugging and lineage tracking (standardized order)
    extraction_date,  -- The actual extraction_date used (for debugging timing deltas)
    coingecko_timestamp_ms,  -- CoinGecko's timestamp in milliseconds (converted from last_updated)
    source_system,
    source_table,
    row_created_at,
    current_timestamp::timestamp_ntz as row_updated_at  -- When this row was last updated in this table
from ranked_data
where rn = 1  -- Only select the most recent row per coingecko_id
order by token_market_cap_rank asc NULLS LAST

