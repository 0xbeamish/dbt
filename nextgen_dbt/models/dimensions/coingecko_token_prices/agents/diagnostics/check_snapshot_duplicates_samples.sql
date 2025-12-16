-- Diagnostic Query: Sample Duplicate Rows
-- 
-- This query shows detailed examples of duplicate rows to help understand:
-- - Which tokens have duplicates
-- - The variance in metrics across duplicates
-- - Whether duplicates have different extraction dates or timestamps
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
        (MAX(current_price) - MIN(current_price)) / NULLIF(AVG(current_price), 0) * 100 as price_variance_pct,
        
        MIN(market_cap) as min_market_cap,
        MAX(market_cap) as max_market_cap,
        (MAX(market_cap) - MIN(market_cap)) / NULLIF(AVG(market_cap), 0) * 100 as market_cap_variance_pct,
        
        -- Check if extraction_date or last_updated differ
        COUNT(DISTINCT extraction_date) as distinct_extraction_dates,
        COUNT(DISTINCT last_updated) as distinct_last_updated,
        MIN(extraction_date) as min_extraction_date,
        MAX(extraction_date) as max_extraction_date,
        MIN(last_updated) as min_last_updated,
        MAX(last_updated) as max_last_updated
    FROM BRONZE.DIMENSIONS.bronze_coingecko_latest_metric_snapshot
    GROUP BY date, coingecko_id
    HAVING COUNT(*) > 1  -- Only show duplicates
)

SELECT
    date,
    coingecko_id,
    duplicate_count,
    ROUND(price_variance_pct, 4) as price_variance_pct,
    ROUND(market_cap_variance_pct, 4) as market_cap_variance_pct,
    ROUND(min_price, 6) as min_price,
    ROUND(max_price, 6) as max_price,
    ROUND(avg_price, 6) as avg_price,
    ROUND(min_market_cap, 2) as min_market_cap,
    ROUND(max_market_cap, 2) as max_market_cap,
    distinct_extraction_dates,
    distinct_last_updated,
    min_extraction_date,
    max_extraction_date,
    min_last_updated,
    max_last_updated,
    CASE 
        WHEN distinct_extraction_dates > 1 THEN 'DIFFERENT extraction_dates'
        WHEN distinct_last_updated > 1 THEN 'DIFFERENT last_updated (same extraction_date)'
        ELSE 'SAME extraction_date and last_updated'
    END as timing_difference_type
FROM duplicate_analysis
ORDER BY price_variance_pct DESC NULLS LAST, market_cap_variance_pct DESC NULLS LAST
LIMIT 50;

