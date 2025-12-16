-- Clustering Cardinality Analysis
-- Run these queries to get distinct value counts for clustering key columns
-- This will help refine clustering recommendations based on actual data

-- ============================================================================
-- RAW LAYER CARDINALITY
-- ============================================================================

-- raw_coingecko_token_prices
SELECT 
    'raw_coingecko_token_prices' as table_name,
    COUNT(DISTINCT extraction_date) as distinct_extraction_date,
    COUNT(DISTINCT coingecko_id) as distinct_coingecko_id,
    COUNT(*) as total_rows,
    COUNT(*) / NULLIF(COUNT(DISTINCT extraction_date), 0) as avg_rows_per_extraction_date,
    COUNT(*) / NULLIF(COUNT(DISTINCT coingecko_id), 0) as avg_rows_per_coingecko_id
FROM RAW.DIMENSIONS.raw_coingecko_token_prices;

-- raw_coingecko_token_market_caps
SELECT 
    'raw_coingecko_token_market_caps' as table_name,
    COUNT(DISTINCT extraction_date) as distinct_extraction_date,
    COUNT(DISTINCT coingecko_id) as distinct_coingecko_id,
    COUNT(*) as total_rows
FROM RAW.DIMENSIONS.raw_coingecko_token_market_caps;

-- raw_coingecko_token_volumes
SELECT 
    'raw_coingecko_token_volumes' as table_name,
    COUNT(DISTINCT extraction_date) as distinct_extraction_date,
    COUNT(DISTINCT coingecko_id) as distinct_coingecko_id,
    COUNT(*) as total_rows
FROM RAW.DIMENSIONS.raw_coingecko_token_volumes;

-- raw_coingecko_token_circulating_supply
SELECT 
    'raw_coingecko_token_circulating_supply' as table_name,
    COUNT(DISTINCT extraction_date) as distinct_extraction_date,
    COUNT(DISTINCT coingecko_id) as distinct_coingecko_id,
    COUNT(*) as total_rows
FROM RAW.DIMENSIONS.raw_coingecko_token_circulating_supply;

-- raw_coingecko_metrics_snapshots
SELECT 
    'raw_coingecko_metrics_snapshots' as table_name,
    COUNT(DISTINCT extraction_date) as distinct_extraction_date,
    COUNT(DISTINCT coingecko_id) as distinct_coingecko_id,
    COUNT(*) as total_rows
FROM RAW.DIMENSIONS.raw_coingecko_metrics_snapshots;

-- ============================================================================
-- BRONZE LAYER CARDINALITY
-- ============================================================================

-- bronze_coingecko_token_prices
SELECT 
    'bronze_coingecko_token_prices' as table_name,
    COUNT(DISTINCT date) as distinct_date,
    COUNT(DISTINCT coingecko_id) as distinct_coingecko_id,
    COUNT(*) as total_rows,
    MIN(date) as min_date,
    MAX(date) as max_date,
    DATEDIFF(day, MIN(date), MAX(date)) as date_range_days
FROM BRONZE.DIMENSIONS.bronze_coingecko_token_prices;

-- bronze_coingecko_token_combined
SELECT 
    'bronze_coingecko_token_combined' as table_name,
    COUNT(DISTINCT date) as distinct_date,
    COUNT(DISTINCT coingecko_id) as distinct_coingecko_id,
    COUNT(*) as total_rows
FROM BRONZE.DIMENSIONS.bronze_coingecko_token_combined;

-- bronze_coingecko_latest_metric_snapshot
SELECT 
    'bronze_coingecko_latest_metric_snapshot' as table_name,
    COUNT(DISTINCT extraction_date) as distinct_extraction_date,
    COUNT(DISTINCT coingecko_id) as distinct_coingecko_id,
    COUNT(*) as total_rows
FROM BRONZE.DIMENSIONS.bronze_coingecko_latest_metric_snapshot;

-- ============================================================================
-- SILVER LAYER CARDINALITY
-- ============================================================================

-- silver_coingecko_token_unified
SELECT 
    'silver_coingecko_token_unified' as table_name,
    COUNT(DISTINCT date) as distinct_date,
    COUNT(DISTINCT coingecko_id) as distinct_coingecko_id,
    COUNT(*) as total_rows
FROM SILVER.DIMENSIONS.silver_coingecko_token_unified;

-- silver_coingecko_token_unified_by_chain
SELECT 
    'silver_coingecko_token_unified_by_chain' as table_name,
    COUNT(DISTINCT date) as distinct_date,
    COUNT(DISTINCT chain) as distinct_chain,
    COUNT(DISTINCT coingecko_id) as distinct_coingecko_id,
    COUNT(DISTINCT contract_address) as distinct_contract_address,
    COUNT(*) as total_rows,
    -- Cardinality ratios
    COUNT(*) / NULLIF(COUNT(DISTINCT date), 0) as avg_rows_per_date,
    COUNT(*) / NULLIF(COUNT(DISTINCT chain), 0) as avg_rows_per_chain,
    COUNT(*) / NULLIF(COUNT(DISTINCT coingecko_id), 0) as avg_rows_per_coingecko_id,
    COUNT(*) / NULLIF(COUNT(DISTINCT contract_address), 0) as avg_rows_per_contract_address
FROM SILVER.DIMENSIONS.silver_coingecko_token_unified_by_chain;

-- ============================================================================
-- GOLD LAYER CARDINALITY (MOST IMPORTANT)
-- ============================================================================

-- dim_daily_chain_token_prices (CRITICAL - has high cardinality contract_address)
SELECT 
    'dim_daily_chain_token_prices' as table_name,
    COUNT(DISTINCT date) as distinct_date,
    COUNT(DISTINCT chain) as distinct_chain,
    COUNT(DISTINCT contract_address) as distinct_contract_address,
    COUNT(*) as total_rows,
    -- Cardinality ratios
    COUNT(*) / NULLIF(COUNT(DISTINCT date), 0) as avg_rows_per_date,
    COUNT(*) / NULLIF(COUNT(DISTINCT chain), 0) as avg_rows_per_chain,
    COUNT(*) / NULLIF(COUNT(DISTINCT contract_address), 0) as avg_rows_per_contract_address,
    -- Check if contract_address is near-unique
    CASE 
        WHEN COUNT(*) / NULLIF(COUNT(DISTINCT contract_address), 0) < 1.1 
        THEN 'NEAR-UNIQUE (high clustering cost)'
        WHEN COUNT(*) / NULLIF(COUNT(DISTINCT contract_address), 0) < 2.0 
        THEN 'HIGH CARDINALITY (expensive clustering)'
        ELSE 'MODERATE CARDINALITY'
    END as contract_address_cardinality_assessment,
    -- Check date range
    MIN(date) as min_date,
    MAX(date) as max_date,
    DATEDIFF(day, MIN(date), MAX(date)) as date_range_days
FROM GOLD.DIMENSIONS.dim_daily_chain_token_prices;

-- dim_daily_token_prices_by_id
SELECT 
    'dim_daily_token_prices_by_id' as table_name,
    COUNT(DISTINCT date) as distinct_date,
    COUNT(DISTINCT coingecko_id) as distinct_coingecko_id,
    COUNT(*) as total_rows,
    COUNT(*) / NULLIF(COUNT(DISTINCT date), 0) as avg_rows_per_date,
    COUNT(*) / NULLIF(COUNT(DISTINCT coingecko_id), 0) as avg_rows_per_coingecko_id
FROM GOLD.DIMENSIONS.dim_daily_token_prices_by_id;

-- ============================================================================
-- CARDINALITY COMPARISON: date vs extraction_date
-- ============================================================================

-- Compare date cardinality across layers
SELECT 
    'date_cardinality_comparison' as analysis,
    COUNT(DISTINCT date) as distinct_dates_in_bronze,
    (SELECT COUNT(DISTINCT extraction_date) FROM RAW.DIMENSIONS.raw_coingecko_token_prices) as distinct_extraction_dates_in_raw,
    MIN(date) as min_date,
    MAX(date) as max_date,
    DATEDIFF(day, MIN(date), MAX(date)) as date_range_days
FROM BRONZE.DIMENSIONS.bronze_coingecko_token_prices;

-- ============================================================================
-- CONTRACT_ADDRESS CARDINALITY ANALYSIS (CRITICAL FOR GOLD)
-- ============================================================================

-- Detailed contract_address analysis for dim_daily_chain_token_prices
SELECT 
    'contract_address_analysis' as analysis,
    COUNT(DISTINCT contract_address) as distinct_contract_addresses,
    COUNT(*) as total_rows,
    COUNT(*) / NULLIF(COUNT(DISTINCT contract_address), 0) as avg_rows_per_contract_address,
    -- Check distribution
    COUNT(DISTINCT chain) as distinct_chains,
    COUNT(DISTINCT date) as distinct_dates,
    -- Cardinality assessment
    CASE 
        WHEN COUNT(*) / NULLIF(COUNT(DISTINCT contract_address), 0) < 1.1 
        THEN 'NEAR-UNIQUE: Clustering cost likely exceeds benefit'
        WHEN COUNT(*) / NULLIF(COUNT(DISTINCT contract_address), 0) < 2.0 
        THEN 'HIGH: Clustering will be expensive'
        WHEN COUNT(*) / NULLIF(COUNT(DISTINCT contract_address), 0) < 10.0 
        THEN 'MODERATE: Clustering may be beneficial'
        ELSE 'LOW: Clustering should be efficient'
    END as clustering_recommendation
FROM GOLD.DIMENSIONS.dim_daily_chain_token_prices;

-- Check contract_address distribution by chain
SELECT 
    chain,
    COUNT(DISTINCT contract_address) as distinct_contract_addresses_per_chain,
    COUNT(*) as total_rows_per_chain,
    COUNT(*) / NULLIF(COUNT(DISTINCT contract_address), 0) as avg_rows_per_contract_address
FROM GOLD.DIMENSIONS.dim_daily_chain_token_prices
GROUP BY chain
ORDER BY distinct_contract_addresses_per_chain DESC;

-- ============================================================================
-- QUERY PATTERN ANALYSIS
-- ============================================================================

-- Check if queries typically filter on all three columns (point lookups)
-- This helps determine if clustering on contract_address is worth the cost
-- (Run this in query history to see actual query patterns)
SELECT 
    'query_pattern_analysis' as note,
    'Check Snowflake query history for dim_daily_chain_token_prices' as instruction,
    'Look for: WHERE date = X AND chain = Y AND contract_address = Z' as pattern_to_find,
    'If most queries use all three columns, clustering on all three is beneficial' as interpretation;

