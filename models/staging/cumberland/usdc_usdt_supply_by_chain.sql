{{
    config(
        materialized="table",
        database="OUTPUT",
        schema="CUMBERLAND",
        snowflake_warehouse="ANALYTICS_XL",
        enabled=false
    )
}}

-- NOTE: This model uses direct table references (e.g., PC_DBT_DB.PROD.*) instead of ref() statements
-- to intentionally avoid creating dependencies in dbt's dependency graph. This allows the model
-- to run independently without waiting for upstream models.

-- Stablecoin Supply Coverage Analysis (as of yesterday)
-- Calculates for USDC and USDT:
-- 1. Supply coverage: Percentage and absolute amount of stablecoin supply labeled to known entities
-- 2. Entity and sector breakdown: Rollup of labeled stablecoin balances by top entities and by category

-- Base aggregates: USDC and USDT, all chains, all categories (labeled and unlabeled) as of yesterday
WITH base_all AS (
    SELECT 
        LOWER(SYMBOL) AS SYMBOL,
        LOWER(CHAIN) AS CHAIN,
        LOWER(ARTEMIS_APPLICATION_ID) AS ARTEMIS_APPLICATION_ID,
        LOWER(ARTEMIS_CATEGORY_ID) AS ARTEMIS_CATEGORY_ID,
        SUM(STABLECOIN_SUPPLY) AS STABLECOIN_SUPPLY,
        COUNT(DISTINCT ADDRESS) AS ADDRESSES
    FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS
    WHERE DATE = DATEADD('day', -1, CURRENT_DATE())
      AND STABLECOIN_SUPPLY > 0 -- remove negative days with missing data
      AND LOWER(SYMBOL) IN ('usdc', 'usdt')  -- USDC and USDT
      -- No category filter - include labeled (all categories) and unlabeled (null category)
    GROUP BY 1, 2, 3, 4
),

-- Count distinct chains by symbol for overall row
chain_count AS (
    SELECT 
        SYMBOL,
        COUNT(DISTINCT CHAIN) AS NUM_CHAINS
    FROM base_all
    GROUP BY SYMBOL
),

-- Overall totals: labeled vs unlabeled supply (aggregated across all chains)
overall_totals AS (
    SELECT 
        ba.SYMBOL,
        'overall' AS CHAIN,
        cc.NUM_CHAINS,
        -- Total stablecoin supply (labeled + unlabeled)
        SUM(ba.STABLECOIN_SUPPLY) AS TOTAL_STABLECOIN_SUPPLY,
        -- Labeled supply (where ARTEMIS_APPLICATION_ID is not null)
        SUM(CASE WHEN ba.ARTEMIS_APPLICATION_ID IS NOT NULL THEN ba.STABLECOIN_SUPPLY ELSE 0 END) AS LABELED_STABLECOIN_SUPPLY,
        -- Unlabeled supply (where ARTEMIS_APPLICATION_ID is null)
        SUM(CASE WHEN ba.ARTEMIS_APPLICATION_ID IS NULL THEN ba.STABLECOIN_SUPPLY ELSE 0 END) AS UNLABELED_STABLECOIN_SUPPLY,
        -- Coverage percentage
        CASE 
            WHEN SUM(ba.STABLECOIN_SUPPLY) > 0 
            THEN (SUM(CASE WHEN ba.ARTEMIS_APPLICATION_ID IS NOT NULL THEN ba.STABLECOIN_SUPPLY ELSE 0 END) / SUM(ba.STABLECOIN_SUPPLY)) * 100
            ELSE 0
        END AS COVERAGE_PERCENTAGE,
        -- Address counts
        SUM(ba.ADDRESSES) AS TOTAL_ADDRESSES,
        SUM(CASE WHEN ba.ARTEMIS_APPLICATION_ID IS NOT NULL THEN ba.ADDRESSES ELSE 0 END) AS LABELED_ADDRESSES,
        SUM(CASE WHEN ba.ARTEMIS_APPLICATION_ID IS NULL THEN ba.ADDRESSES ELSE 0 END) AS UNLABELED_ADDRESSES
    FROM base_all ba
    INNER JOIN chain_count cc
        ON ba.SYMBOL = cc.SYMBOL
    GROUP BY ba.SYMBOL, cc.NUM_CHAINS
),

-- By-chain totals: labeled vs unlabeled supply (one row per symbol and chain)
by_chain_totals AS (
    SELECT 
        SYMBOL,
        CHAIN,
        1 AS NUM_CHAINS,
        -- Total stablecoin supply (labeled + unlabeled)
        SUM(STABLECOIN_SUPPLY) AS TOTAL_STABLECOIN_SUPPLY,
        -- Labeled supply (where ARTEMIS_APPLICATION_ID is not null)
        SUM(CASE WHEN ARTEMIS_APPLICATION_ID IS NOT NULL THEN STABLECOIN_SUPPLY ELSE 0 END) AS LABELED_STABLECOIN_SUPPLY,
        -- Unlabeled supply (where ARTEMIS_APPLICATION_ID is null)
        SUM(CASE WHEN ARTEMIS_APPLICATION_ID IS NULL THEN STABLECOIN_SUPPLY ELSE 0 END) AS UNLABELED_STABLECOIN_SUPPLY,
        -- Coverage percentage
        CASE 
            WHEN SUM(STABLECOIN_SUPPLY) > 0 
            THEN (SUM(CASE WHEN ARTEMIS_APPLICATION_ID IS NOT NULL THEN STABLECOIN_SUPPLY ELSE 0 END) / SUM(STABLECOIN_SUPPLY)) * 100
            ELSE 0
        END AS COVERAGE_PERCENTAGE,
        -- Address counts
        SUM(ADDRESSES) AS TOTAL_ADDRESSES,
        SUM(CASE WHEN ARTEMIS_APPLICATION_ID IS NOT NULL THEN ADDRESSES ELSE 0 END) AS LABELED_ADDRESSES,
        SUM(CASE WHEN ARTEMIS_APPLICATION_ID IS NULL THEN ADDRESSES ELSE 0 END) AS UNLABELED_ADDRESSES
    FROM base_all
    GROUP BY SYMBOL, CHAIN
),

-- Union overall and by-chain results
combined_totals AS (
    SELECT * FROM overall_totals
    UNION ALL
    SELECT * FROM by_chain_totals
)

SELECT 
    DATEADD('day', -1, CURRENT_DATE()) AS DATE,
    ct.SYMBOL,
    ct.CHAIN,
    ct.NUM_CHAINS,
    -- Coverage metrics
    COALESCE(ct.TOTAL_STABLECOIN_SUPPLY, 0) AS TOTAL_STABLECOIN_SUPPLY,
    COALESCE(ct.LABELED_STABLECOIN_SUPPLY, 0) AS LABELED_STABLECOIN_SUPPLY,
    COALESCE(ct.UNLABELED_STABLECOIN_SUPPLY, 0) AS UNLABELED_STABLECOIN_SUPPLY,
    COALESCE(ct.COVERAGE_PERCENTAGE, 0) AS COVERAGE_PERCENTAGE,
    COALESCE(ct.TOTAL_ADDRESSES, 0) AS TOTAL_ADDRESSES,
    COALESCE(ct.LABELED_ADDRESSES, 0) AS LABELED_ADDRESSES,
    COALESCE(ct.UNLABELED_ADDRESSES, 0) AS UNLABELED_ADDRESSES
FROM combined_totals ct
ORDER BY ct.SYMBOL, ct.CHAIN = 'overall' DESC, ct.CHAIN

