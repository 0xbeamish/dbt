-- Comparison Query: Sample Tokens Where V1 and V2 Select Different Rows
--
-- This query shows detailed examples of tokens where V1 (averaging) and V2 (most recent row)
-- select different source rows. This helps understand when the approaches diverge.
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
        -- Calculate price differences
        ABS(v1.token_current_price - v2.token_current_price) as price_diff_absolute,
        CASE 
            WHEN v1.token_current_price IS NULL OR v2.token_current_price IS NULL THEN NULL
            WHEN v1.token_current_price = 0 THEN NULL
            ELSE ABS(v1.token_current_price - v2.token_current_price) / v1.token_current_price * 100
        END as price_diff_pct
    FROM v1_data v1
    FULL OUTER JOIN v2_data v2
        ON v1.date = v2.date
        AND v1.coingecko_id = v2.coingecko_id
)

SELECT
    date,
    coingecko_id,
    v1_price,
    v2_price,
    ROUND(price_diff_absolute, 6) as price_diff_absolute,
    ROUND(price_diff_pct, 4) as price_diff_pct,
    v1_market_cap,
    v2_market_cap,
    ROUND(ABS(v1_market_cap - v2_market_cap), 2) as market_cap_diff_absolute,
    CASE 
        WHEN v1_market_cap IS NULL OR v2_market_cap IS NULL THEN NULL
        WHEN v1_market_cap = 0 THEN NULL
        ELSE ROUND(ABS(v1_market_cap - v2_market_cap) / v1_market_cap * 100, 4)
    END as market_cap_diff_pct,
    v1_extraction_date,
    v2_extraction_date,
    CASE WHEN v1_extraction_date != v2_extraction_date THEN 'DIFFERENT' ELSE 'SAME' END as extraction_date_match,
    v1_coingecko_timestamp_ms,
    v2_coingecko_timestamp_ms,
    CASE WHEN v1_coingecko_timestamp_ms != v2_coingecko_timestamp_ms THEN 'DIFFERENT' ELSE 'SAME' END as timestamp_match,
    row_selection_difference
FROM comparison
WHERE (
    -- Show tokens with differences: either different row selection OR price/market cap differences
    row_selection_difference != 'SAME row selected'
    OR (price_diff_pct IS NOT NULL AND price_diff_pct > 0)
    OR (v1_market_cap IS NOT NULL AND v2_market_cap IS NOT NULL AND ABS(v1_market_cap - v2_market_cap) > 0)
)
ORDER BY 
    -- Prioritize: different row selection first, then by price difference
    CASE 
        WHEN row_selection_difference != 'SAME row selected' THEN 1
        ELSE 2
    END,
    price_diff_pct DESC NULLS LAST,  -- Show largest price differences first
    date DESC,
    coingecko_id
LIMIT 100;

