-- Diagnostic Query: Summary Statistics for Duplicate Analysis
-- 
-- This query provides aggregate statistics about duplicates in the filtered snapshot table:
-- - Total duplicate groups and rows
-- - Variance in key metrics (price, market cap)
-- - Timing differences (extraction_date, last_updated)
-- - Data quality checks (symbol, name differences)
--
-- Run this against: BRONZE.DIMENSIONS.bronze_coingecko_latest_metric_snapshot

WITH duplicate_analysis AS (
    SELECT
        date,
        coingecko_id,
        COUNT(*) as duplicate_count,
        -- Check variance in key metrics
        MIN(current_price) as min_price,
        MAX(current_price) as max_price,
        AVG(current_price) as avg_price,
        STDDEV(current_price) as price_stddev,
        (MAX(current_price) - MIN(current_price)) / NULLIF(AVG(current_price), 0) * 100 as price_variance_pct,
        
        MIN(market_cap) as min_market_cap,
        MAX(market_cap) as max_market_cap,
        STDDEV(market_cap) as market_cap_stddev,
        (MAX(market_cap) - MIN(market_cap)) / NULLIF(AVG(market_cap), 0) * 100 as market_cap_variance_pct,
        
        -- Check if extraction_date or last_updated differ (indicates timing differences)
        COUNT(DISTINCT extraction_date) as distinct_extraction_dates,
        COUNT(DISTINCT last_updated) as distinct_last_updated,
        MIN(extraction_date) as min_extraction_date,
        MAX(extraction_date) as max_extraction_date,
        MIN(last_updated) as min_last_updated,
        MAX(last_updated) as max_last_updated,
        
        -- Check if other fields differ
        COUNT(DISTINCT symbol) as distinct_symbols,
        COUNT(DISTINCT name) as distinct_names
    FROM BRONZE.DIMENSIONS.bronze_coingecko_latest_metric_snapshot
    GROUP BY date, coingecko_id
    HAVING COUNT(*) > 1  -- Only show duplicates
)

SELECT
    COUNT(*) as total_duplicate_groups,
    SUM(duplicate_count) as total_duplicate_rows,
    AVG(duplicate_count) as avg_duplicates_per_group,
    MAX(duplicate_count) as max_duplicates_per_group,
    
    -- Price variance analysis
    COUNT(CASE WHEN price_variance_pct > 1 THEN 1 END) as groups_with_price_variance_over_1pct,
    COUNT(CASE WHEN price_variance_pct > 5 THEN 1 END) as groups_with_price_variance_over_5pct,
    COUNT(CASE WHEN price_variance_pct > 10 THEN 1 END) as groups_with_price_variance_over_10pct,
    ROUND(AVG(price_variance_pct), 6) as avg_price_variance_pct,
    ROUND(MAX(price_variance_pct), 6) as max_price_variance_pct,
    
    -- Market cap variance analysis
    COUNT(CASE WHEN market_cap_variance_pct > 1 THEN 1 END) as groups_with_market_cap_variance_over_1pct,
    COUNT(CASE WHEN market_cap_variance_pct > 5 THEN 1 END) as groups_with_market_cap_variance_over_5pct,
    ROUND(AVG(market_cap_variance_pct), 6) as avg_market_cap_variance_pct,
    ROUND(MAX(market_cap_variance_pct), 6) as max_market_cap_variance_pct,
    
    -- Timing analysis
    COUNT(CASE WHEN distinct_extraction_dates > 1 THEN 1 END) as groups_with_different_extraction_dates,
    COUNT(CASE WHEN distinct_last_updated > 1 THEN 1 END) as groups_with_different_last_updated,
    
    -- Data quality checks
    COUNT(CASE WHEN distinct_symbols > 1 THEN 1 END) as groups_with_different_symbols,
    COUNT(CASE WHEN distinct_names > 1 THEN 1 END) as groups_with_different_names
FROM duplicate_analysis;

