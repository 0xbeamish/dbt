-- Diagnostic Query: Show Duplicate Rows in Raw Table
-- 
-- This query shows actual duplicate rows from the raw table for the latest extraction_date.
-- Helps understand why duplicates exist and whether they're timing differences or true duplicates.
--
-- Run this against: RAW.DIMENSIONS.raw_coingecko_metrics_snapshots

WITH latest_extraction AS (
    SELECT max(extraction_date) as max_extraction_date
    FROM RAW.DIMENSIONS.raw_coingecko_metrics_snapshots
),

duplicate_coingecko_ids AS (
    SELECT 
        coingecko_id,
        COUNT(*) as duplicate_count
    FROM RAW.DIMENSIONS.raw_coingecko_metrics_snapshots
    WHERE extraction_date = (SELECT max_extraction_date FROM latest_extraction)
    GROUP BY coingecko_id
    HAVING COUNT(*) > 1
)

SELECT
    r.extraction_date,
    r.coingecko_id,
    r.symbol,
    r.name,
    r.current_price,
    r.market_cap,
    r.market_cap_rank,
    r.total_volume,
    r.circulating_supply,
    r.last_updated,
    -- Show differences between duplicates
    d.duplicate_count,
    ROW_NUMBER() OVER (
        PARTITION BY r.coingecko_id 
        ORDER BY r.last_updated DESC, r.extraction_date DESC
    ) as duplicate_rank,
    -- Calculate variance for this token across duplicates
    MIN(r.current_price) OVER (PARTITION BY r.coingecko_id) as min_price_in_group,
    MAX(r.current_price) OVER (PARTITION BY r.coingecko_id) as max_price_in_group,
    CASE 
        WHEN MIN(r.current_price) OVER (PARTITION BY r.coingecko_id) = 0 THEN NULL
        ELSE ROUND(
            (MAX(r.current_price) OVER (PARTITION BY r.coingecko_id) - 
             MIN(r.current_price) OVER (PARTITION BY r.coingecko_id)) / 
            MIN(r.current_price) OVER (PARTITION BY r.coingecko_id) * 100, 
            4
        )
    END as price_variance_pct_in_group,
    MIN(r.last_updated) OVER (PARTITION BY r.coingecko_id) as min_last_updated_in_group,
    MAX(r.last_updated) OVER (PARTITION BY r.coingecko_id) as max_last_updated_in_group,
    CASE 
        WHEN MIN(r.last_updated) OVER (PARTITION BY r.coingecko_id) != 
             MAX(r.last_updated) OVER (PARTITION BY r.coingecko_id) 
        THEN 'DIFFERENT timestamps'
        ELSE 'SAME timestamp'
    END as timestamp_difference
FROM RAW.DIMENSIONS.raw_coingecko_metrics_snapshots r
INNER JOIN duplicate_coingecko_ids d
    ON r.coingecko_id = d.coingecko_id
WHERE r.extraction_date = (SELECT max_extraction_date FROM latest_extraction)
ORDER BY 
    d.duplicate_count DESC,  -- Show tokens with most duplicates first
    r.coingecko_id,
    r.last_updated DESC,      -- Most recent first within each duplicate group
    r.extraction_date DESC
LIMIT 100;  -- Adjust limit as needed

-- Alternative: Show summary of duplicates with key differences
-- Uncomment to see a more compact view
/*
WITH latest_extraction AS (
    SELECT max(extraction_date) as max_extraction_date
    FROM RAW.DIMENSIONS.raw_coingecko_metrics_snapshots
)
SELECT
    coingecko_id,
    COUNT(*) as duplicate_count,
    COUNT(DISTINCT last_updated) as distinct_timestamps,
    MIN(last_updated) as earliest_timestamp,
    MAX(last_updated) as latest_timestamp,
    MIN(current_price) as min_price,
    MAX(current_price) as max_price,
    AVG(current_price) as avg_price,
    ROUND((MAX(current_price) - MIN(current_price)) / NULLIF(AVG(current_price), 0) * 100, 4) as price_variance_pct,
    MIN(market_cap) as min_market_cap,
    MAX(market_cap) as max_market_cap,
    CASE 
        WHEN MIN(last_updated) != MAX(last_updated) THEN 'DIFFERENT timestamps'
        ELSE 'SAME timestamp'
    END as timing_difference
FROM RAW.DIMENSIONS.raw_coingecko_metrics_snapshots
WHERE extraction_date = (SELECT max_extraction_date FROM latest_extraction)
GROUP BY coingecko_id
HAVING COUNT(*) > 1
ORDER BY duplicate_count DESC, price_variance_pct DESC NULLS LAST
LIMIT 50;
*/

