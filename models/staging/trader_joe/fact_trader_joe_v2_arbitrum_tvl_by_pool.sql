{{
    config(
        materialized="table",
        snowflake_warehouse="TRADER_JOE",
    )
}}

-- Aggregates Trader Joe V2 Arbitrum TVL by pool
-- Joins with pool metadata to get token pairs and version info

WITH tvl_data AS (
    SELECT *
    FROM {{ ref('fact_trader_joe_v2_arbitrum_tvl') }}
    WHERE balance IS NOT NULL
),

pool_metadata AS (
    SELECT
        address AS pool,
        token_x AS token_0,
        token_y AS token_1,
        version,
        chain
    FROM {{ ref('fact_trader_joe_v2_lbpair_pools') }}
    WHERE chain = 'arbitrum'
),

aggregated AS (
    SELECT
        t.date,
        p.chain,
        'trader_joe' AS app,
        p.version,
        'DeFi' AS category,
        p.pool,
        p.token_0,
        MAX(CASE WHEN LOWER(t.contract_address) = LOWER(p.token_0) THEN t.symbol END) AS token_0_symbol,
        p.token_1,
        MAX(CASE WHEN LOWER(t.contract_address) = LOWER(p.token_1) THEN t.symbol END) AS token_1_symbol,
        SUM(t.balance) AS tvl
    FROM tvl_data t
    INNER JOIN pool_metadata p ON LOWER(t.address) = LOWER(p.pool)
    GROUP BY t.date, p.chain, p.version, p.pool, p.token_0, p.token_1
)

SELECT
    date,
    chain,
    app,
    version,
    category,
    pool,
    token_0,
    token_0_symbol,
    token_1,
    token_1_symbol,
    tvl
FROM aggregated
WHERE tvl > 0
    -- Blacklist pools with unreliable price data
    AND LOWER(pool) NOT IN (
        '0xc1bd8c3bc926d25836c325f35cce8f9f538d82d4'  -- LOTUS/WETH: CoinGecko price data issues causing artificial spikes
    )
ORDER BY date DESC, tvl DESC
