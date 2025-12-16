-- Examples of cases where multiple coingecko_ids exist for same (date, chain, contract_address)
-- This shows what would happen if we add coingecko_id to the final table

WITH source_data AS (
    SELECT 
        date,
        chain,
        contract_address,
        coingecko_id,
        price,
        symbol,
        decimals
    FROM SILVER.COINGECKO_TOKEN_PRICES.silver_coingecko_token_unified_by_chain
),

problematic_cases AS (
    SELECT 
        date,
        chain,
        contract_address,
        COUNT(DISTINCT coingecko_id) AS n_coingecko_ids,
        LISTAGG(DISTINCT coingecko_id, ', ') WITHIN GROUP (ORDER BY coingecko_id) AS coingecko_ids,
        COUNT(*) AS total_rows
    FROM source_data
    GROUP BY date, chain, contract_address
    HAVING COUNT(DISTINCT coingecko_id) > 1
)

-- Show detailed examples
SELECT 
    pc.date,
    pc.chain,
    pc.contract_address,
    pc.n_coingecko_ids,
    pc.coingecko_ids,
    sd.coingecko_id,
    sd.price,
    sd.symbol,
    sd.decimals
FROM problematic_cases pc
INNER JOIN source_data sd
    ON pc.date = sd.date
    AND pc.chain = sd.chain
    AND pc.contract_address = sd.contract_address
ORDER BY pc.n_coingecko_ids DESC, pc.date DESC, pc.chain, pc.contract_address, sd.coingecko_id
LIMIT 50;

