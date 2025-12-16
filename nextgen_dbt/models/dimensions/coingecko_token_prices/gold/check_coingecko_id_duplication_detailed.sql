-- Detailed query to check if adding coingecko_id would cause duplication
-- Shows actual examples of (date, chain, contract_address) with multiple coingecko_ids

WITH base_data AS (
    SELECT 
        date,
        chain,
        contract_address,
        coingecko_id,
        price,
        symbol,
        decimals
    FROM GOLD.COINGECKO_TOKEN_PRICES.daily_token_prices_by_chain
),

-- Find combinations with multiple coingecko_ids
problematic_combinations AS (
    SELECT 
        date,
        chain,
        contract_address,
        COUNT(DISTINCT coingecko_id) AS n_coingecko_ids,
        LISTAGG(DISTINCT coingecko_id, ', ') WITHIN GROUP (ORDER BY coingecko_id) AS coingecko_ids,
        COUNT(*) AS total_rows
    FROM base_data
    GROUP BY date, chain, contract_address
    HAVING COUNT(DISTINCT coingecko_id) > 1
)

-- Show summary
SELECT 
    '=== SUMMARY ===' AS section,
    NULL AS date,
    NULL AS chain,
    NULL AS contract_address,
    NULL AS n_coingecko_ids,
    NULL AS coingecko_ids,
    NULL AS total_rows,
    NULL AS coingecko_id,
    NULL AS price,
    NULL AS symbol,
    NULL AS decimals
FROM problematic_combinations
LIMIT 1

UNION ALL

SELECT 
    'Total problematic combinations' AS section,
    NULL,
    NULL,
    NULL,
    COUNT(*) AS n_coingecko_ids,
    NULL,
    SUM(total_rows) AS total_rows,
    NULL,
    NULL,
    NULL,
    NULL
FROM problematic_combinations

UNION ALL

SELECT 
    '=== EXAMPLES ===' AS section,
    NULL,
    NULL,
    NULL,
    NULL,
    NULL,
    NULL,
    NULL,
    NULL,
    NULL,
    NULL,
    NULL
FROM problematic_combinations
LIMIT 1

UNION ALL

-- Show detailed examples
SELECT 
    'Example' AS section,
    pc.date,
    pc.chain,
    pc.contract_address,
    pc.n_coingecko_ids,
    pc.coingecko_ids,
    pc.total_rows,
    bd.coingecko_id,
    bd.price,
    bd.symbol,
    bd.decimals
FROM problematic_combinations pc
INNER JOIN base_data bd
    ON pc.date = bd.date
    AND pc.chain = bd.chain
    AND pc.contract_address = bd.contract_address
ORDER BY pc.n_coingecko_ids DESC, pc.date DESC, pc.chain, pc.contract_address, bd.coingecko_id
LIMIT 50

