-- Simple query to check if adding coingecko_id would cause duplication
-- Run this against the SOURCE table (silver) to see if multiple coingecko_ids
-- exist for the same (date, chain, contract_address) combination
--
-- INTERPRETATION:
-- - If combinations_with_multiple_ids > 0: Adding coingecko_id WILL cause duplication
-- - If pct_with_multiple_ids is high: Significant duplication risk
-- - If cases_with_different_prices > 0: Multiple coingecko_ids have different prices (data quality issue)

WITH source_data AS (
    SELECT 
        date,
        chain,
        contract_address,
        coingecko_id,
        price
    FROM SILVER.COINGECKO_TOKEN_PRICES.silver_coingecko_token_unified_by_chain
),

analysis AS (
    SELECT 
        date,
        chain,
        contract_address,
        COUNT(DISTINCT coingecko_id) AS n_coingecko_ids,
        COUNT(*) AS total_rows,
        LISTAGG(DISTINCT coingecko_id, ', ') WITHIN GROUP (ORDER BY coingecko_id) AS coingecko_ids,
        MIN(price) AS min_price,
        MAX(price) AS max_price,
        CASE WHEN MIN(price) != MAX(price) THEN 'YES' ELSE 'NO' END AS prices_differ
    FROM source_data
    GROUP BY date, chain, contract_address
)

-- Summary statistics
SELECT 
    COUNT(*) AS total_combinations,
    SUM(CASE WHEN n_coingecko_ids = 1 THEN 1 ELSE 0 END) AS combinations_with_1_id,
    SUM(CASE WHEN n_coingecko_ids > 1 THEN 1 ELSE 0 END) AS combinations_with_multiple_ids,
    ROUND(100.0 * SUM(CASE WHEN n_coingecko_ids > 1 THEN 1 ELSE 0 END) / COUNT(*), 4) AS pct_with_multiple_ids,
    MAX(n_coingecko_ids) AS max_ids_per_combination,
    SUM(CASE WHEN prices_differ = 'YES' THEN 1 ELSE 0 END) AS cases_with_different_prices
FROM analysis;

