-- Query to check if adding coingecko_id to daily_token_prices_by_chain
-- would cause duplication when joining on (date, chain, contract_address)
--
-- This checks for cases where the same (date, chain, contract_address) 
-- combination has multiple coingecko_id values in the SOURCE data (silver layer)

WITH source_data AS (
    SELECT 
        date,
        chain,
        contract_address,
        coingecko_id,
        price
    FROM SILVER.COINGECKO_TOKEN_PRICES.silver_coingecko_token_unified_by_chain
),

-- Count distinct coingecko_id per (date, chain, contract_address)
coingecko_id_analysis AS (
    SELECT 
        date,
        chain,
        contract_address,
        COUNT(DISTINCT coingecko_id) AS n_coingecko_ids,
        COUNT(*) AS total_rows,
        LISTAGG(DISTINCT coingecko_id, ', ') WITHIN GROUP (ORDER BY coingecko_id) AS coingecko_ids,
        -- Check if prices differ when multiple coingecko_ids exist
        MIN(price) AS min_price,
        MAX(price) AS max_price,
        CASE WHEN MIN(price) != MAX(price) THEN 'YES' ELSE 'NO' END AS prices_differ
    FROM source_data
    GROUP BY date, chain, contract_address
)

-- Summary statistics
SELECT 
    '=== SUMMARY ===' AS metric,
    COUNT(*) AS value,
    NULL AS date,
    NULL AS chain,
    NULL AS contract_address,
    NULL AS n_coingecko_ids,
    NULL AS coingecko_ids,
    NULL AS total_rows,
    NULL AS prices_differ
FROM coingecko_id_analysis

UNION ALL

SELECT 
    'Total (date, chain, contract_address) combinations' AS metric,
    COUNT(*) AS value,
    NULL, NULL, NULL, NULL, NULL, NULL, NULL
FROM coingecko_id_analysis

UNION ALL

SELECT 
    'Combinations with exactly 1 coingecko_id' AS metric,
    SUM(CASE WHEN n_coingecko_ids = 1 THEN 1 ELSE 0 END) AS value,
    NULL, NULL, NULL, NULL, NULL, NULL, NULL
FROM coingecko_id_analysis

UNION ALL

SELECT 
    'Combinations with multiple coingecko_ids' AS metric,
    SUM(CASE WHEN n_coingecko_ids > 1 THEN 1 ELSE 0 END) AS value,
    NULL, NULL, NULL, NULL, NULL, NULL, NULL
FROM coingecko_id_analysis

UNION ALL

SELECT 
    'Percentage with multiple coingecko_ids' AS metric,
    ROUND(100.0 * SUM(CASE WHEN n_coingecko_ids > 1 THEN 1 ELSE 0 END) / COUNT(*), 4) AS value,
    NULL, NULL, NULL, NULL, NULL, NULL, NULL
FROM coingecko_id_analysis

UNION ALL

SELECT 
    'Max coingecko_ids per combination' AS metric,
    MAX(n_coingecko_ids) AS value,
    NULL, NULL, NULL, NULL, NULL, NULL, NULL
FROM coingecko_id_analysis

UNION ALL

SELECT 
    'Cases where prices differ for same (date,chain,contract)' AS metric,
    SUM(CASE WHEN prices_differ = 'YES' THEN 1 ELSE 0 END) AS value,
    NULL, NULL, NULL, NULL, NULL, NULL, NULL
FROM coingecko_id_analysis

UNION ALL

-- Distribution of coingecko_id counts
SELECT 
    CONCAT('Distribution: ', n_coingecko_ids, ' coingecko_id(s)') AS metric,
    COUNT(*) AS value,
    NULL, NULL, NULL, NULL, NULL, NULL, NULL
FROM coingecko_id_analysis
GROUP BY n_coingecko_ids
ORDER BY n_coingecko_ids

UNION ALL

-- Sample problematic cases
SELECT 
    '=== SAMPLE CASES (multiple coingecko_ids) ===' AS metric,
    NULL AS value,
    NULL, NULL, NULL, NULL, NULL, NULL, NULL
FROM coingecko_id_analysis
WHERE n_coingecko_ids > 1
LIMIT 1

UNION ALL

SELECT 
    'Example' AS metric,
    NULL AS value,
    date,
    chain,
    contract_address,
    n_coingecko_ids,
    coingecko_ids,
    total_rows,
    prices_differ
FROM coingecko_id_analysis
WHERE n_coingecko_ids > 1
ORDER BY n_coingecko_ids DESC, total_rows DESC, date DESC
LIMIT 20
