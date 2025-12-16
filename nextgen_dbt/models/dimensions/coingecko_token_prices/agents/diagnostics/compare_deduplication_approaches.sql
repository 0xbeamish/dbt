-- Comparison Query: V1 (AVG/MAX aggregation) vs V2 (Window function - most recent row)
--
-- This query compares the two deduplication approaches to determine:
-- 1. Do V1 and V2 select different source rows? (extraction_date, timestamp differences)
-- 2. How many tokens are affected by the different approaches?
-- 3. Sample of tokens where approaches differ
--
-- Key Question: When duplicates exist, does V1 (averaging) vs V2 (most recent row) select different source data?
--
-- Run this after both models are built:
-- - BRONZE.DIMENSIONS.bronze_coingecko_metric_snapshot_deduplicated (V1)
-- - BRONZE.DIMENSIONS.bronze_coingecko_metric_snapshot_deduplicated_v2 (V2)

WITH v1_data AS (
    SELECT
        date,
        coingecko_id,
        token_current_price,
        token_market_cap,
        extraction_date as v1_extraction_date,
        coingecko_timestamp_ms as v1_coingecko_timestamp_ms
    FROM BRONZE.DIMENSIONS.bronze_coingecko_metric_snapshot_deduplicated
),

v2_data AS (
    SELECT
        date,
        coingecko_id,
        token_current_price,
        token_market_cap,
        extraction_date as v2_extraction_date,
        coingecko_timestamp_ms as v2_coingecko_timestamp_ms
    FROM BRONZE.DIMENSIONS.bronze_coingecko_metric_snapshot_deduplicated_v2
),

comparison AS (
    SELECT
        COALESCE(v1.date, v2.date) as date,
        COALESCE(v1.coingecko_id, v2.coingecko_id) as coingecko_id,
        v1.token_current_price as v1_price,
        v2.token_current_price as v2_price,
        v1.token_market_cap as v1_market_cap,
        v2.token_market_cap as v2_market_cap,
        v1.v1_extraction_date,
        v2.v2_extraction_date,
        v1.v1_coingecko_timestamp_ms,
        v2.v2_coingecko_timestamp_ms,
        -- Determine if different rows were selected
        CASE 
            WHEN v1.v1_extraction_date != v2.v2_extraction_date THEN 'DIFFERENT extraction_date'
            WHEN v1.v1_coingecko_timestamp_ms != v2.v2_coingecko_timestamp_ms THEN 'DIFFERENT timestamp (same extraction_date)'
            ELSE 'SAME row selected'
        END as row_selection_difference,
        -- Calculate price differences (V1 averages, V2 uses single row - may differ even if same source row)
        ABS(v1.token_current_price - v2.token_current_price) as price_diff_absolute,
        CASE 
            WHEN v1.token_current_price IS NULL OR v2.token_current_price IS NULL THEN NULL
            WHEN v1.token_current_price = 0 THEN NULL
            ELSE ABS(v1.token_current_price - v2.token_current_price) / v1.token_current_price * 100
        END as price_diff_pct,
        ABS(v1.token_market_cap - v2.token_market_cap) as market_cap_diff_absolute,
        CASE 
            WHEN v1.token_market_cap IS NULL OR v2.token_market_cap IS NULL THEN NULL
            WHEN v1.token_market_cap = 0 THEN NULL
            ELSE ABS(v1.token_market_cap - v2.token_market_cap) / v1.token_market_cap * 100
        END as market_cap_diff_pct
    FROM v1_data v1
    FULL OUTER JOIN v2_data v2
        ON v1.date = v2.date
        AND v1.coingecko_id = v2.coingecko_id
)

-- Summary Statistics
SELECT
    COUNT(*) as total_tokens,
    COUNT(CASE WHEN v1_extraction_date IS NULL THEN 1 END) as tokens_only_in_v2,
    COUNT(CASE WHEN v2_extraction_date IS NULL THEN 1 END) as tokens_only_in_v1,
    COUNT(CASE WHEN v1_extraction_date IS NOT NULL AND v2_extraction_date IS NOT NULL THEN 1 END) as tokens_in_both,
    
    -- Row selection differences
    COUNT(CASE WHEN row_selection_difference = 'SAME row selected' THEN 1 END) as tokens_with_same_row_selected,
    COUNT(CASE WHEN row_selection_difference = 'DIFFERENT extraction_date' THEN 1 END) as tokens_with_different_extraction_date,
    COUNT(CASE WHEN row_selection_difference = 'DIFFERENT timestamp (same extraction_date)' THEN 1 END) as tokens_with_different_timestamp,
    COUNT(CASE WHEN row_selection_difference != 'SAME row selected' THEN 1 END) as tokens_with_different_row_selected,
    ROUND(
        COUNT(CASE WHEN row_selection_difference != 'SAME row selected' THEN 1 END) * 100.0 / 
        NULLIF(COUNT(CASE WHEN v1_extraction_date IS NOT NULL AND v2_extraction_date IS NOT NULL THEN 1 END), 0),
        2
    ) as pct_tokens_with_different_row_selected,
    
    -- Price differences (V1 averages duplicates, V2 uses single row - may differ even when same source)
    COUNT(CASE WHEN price_diff_absolute > 0 THEN 1 END) as tokens_with_price_difference,
    COUNT(CASE WHEN price_diff_pct > 0.01 THEN 1 END) as tokens_with_price_diff_over_0_01pct,
    COUNT(CASE WHEN price_diff_pct > 0.1 THEN 1 END) as tokens_with_price_diff_over_0_1pct,
    COUNT(CASE WHEN price_diff_pct > 1 THEN 1 END) as tokens_with_price_diff_over_1pct,
    ROUND(AVG(price_diff_pct), 6) as avg_price_diff_pct,
    ROUND(MAX(price_diff_pct), 6) as max_price_diff_pct,
    ROUND(MIN(price_diff_pct), 6) as min_price_diff_pct,
    
    -- Market cap differences
    COUNT(CASE WHEN market_cap_diff_absolute > 0 THEN 1 END) as tokens_with_market_cap_difference,
    COUNT(CASE WHEN market_cap_diff_pct > 0.01 THEN 1 END) as tokens_with_market_cap_diff_over_0_01pct,
    COUNT(CASE WHEN market_cap_diff_pct > 0.1 THEN 1 END) as tokens_with_market_cap_diff_over_0_1pct,
    COUNT(CASE WHEN market_cap_diff_pct > 1 THEN 1 END) as tokens_with_market_cap_diff_over_1pct,
    ROUND(AVG(market_cap_diff_pct), 6) as avg_market_cap_diff_pct,
    ROUND(MAX(market_cap_diff_pct), 6) as max_market_cap_diff_pct
FROM comparison;

