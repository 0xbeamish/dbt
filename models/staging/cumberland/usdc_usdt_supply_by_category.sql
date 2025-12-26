{{
    config(
        materialized="table",
        database="OUTPUT",
        schema="CUMBERLAND",
        warehouse="ANALYTICS_XL",
        enabled=false
    )
}}

-- NOTE: This model uses direct table references (e.g., PC_DBT_DB.PROD.*) instead of ref() statements
-- to intentionally avoid creating dependencies in dbt's dependency graph. This allows the model
-- to run independently without waiting for upstream models.

-- Stablecoin Supply Analysis by Category (as of yesterday)
-- Calculates USDC and USDT supply breakdown by Artemis category (sector)
-- Rows with no category_id are grouped as "UNLABELED"

-- Base aggregates: USDC and USDT, all chains, group by symbol and category (null categories become 'unlabeled')
WITH base_all AS (
    SELECT 
        LOWER(SYMBOL) AS SYMBOL,
        LOWER(CHAIN) AS CHAIN,
        COALESCE(LOWER(ARTEMIS_CATEGORY_ID), 'unlabeled') AS CATEGORY,
        LOWER(ARTEMIS_APPLICATION_ID) AS ARTEMIS_APPLICATION_ID,
        SUM(STABLECOIN_SUPPLY) AS STABLECOIN_SUPPLY,
        COUNT(DISTINCT ADDRESS) AS ADDRESSES
    FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS
    WHERE DATE = DATEADD('day', -1, CURRENT_DATE())
      AND STABLECOIN_SUPPLY > 0 -- remove negative days with missing data
      AND LOWER(SYMBOL) IN ('usdc', 'usdt')  -- USDC and USDT
    GROUP BY 1, 2, 3, 4
),

-- Address-level supply by symbol and category (for median calculation)
address_supply AS (
    SELECT 
        LOWER(SYMBOL) AS SYMBOL,
        COALESCE(LOWER(ARTEMIS_CATEGORY_ID), 'unlabeled') AS CATEGORY,
        ADDRESS,
        SUM(STABLECOIN_SUPPLY) AS SUPPLY_PER_ADDRESS
    FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS
    WHERE DATE = DATEADD('day', -1, CURRENT_DATE())
      AND STABLECOIN_SUPPLY > 0
      AND LOWER(SYMBOL) IN ('usdc', 'usdt')
    GROUP BY 1, 2, 3
),

-- Calculate median supply per address by symbol and category
median_supply_by_category AS (
    SELECT 
        SYMBOL,
        CATEGORY,
        MEDIAN(SUPPLY_PER_ADDRESS) AS MEDIAN_SUPPLY_PER_ADDRESS
    FROM address_supply
    GROUP BY SYMBOL, CATEGORY
),

-- Calculate total supply by symbol across all categories for percentage calculations
total_supply AS (
    SELECT 
        SYMBOL,
        SUM(STABLECOIN_SUPPLY) AS TOTAL_SUPPLY_ALL_CATEGORIES
    FROM base_all
    GROUP BY SYMBOL
),

-- By-category totals: one row per symbol and category (including 'unlabeled' for null categories)
by_category_totals AS (
    SELECT 
        SYMBOL,
        CATEGORY,
        COUNT(DISTINCT CHAIN) AS NUM_CHAINS,
        -- Total stablecoin supply
        SUM(STABLECOIN_SUPPLY) AS TOTAL_STABLECOIN_SUPPLY,
        -- Address counts
        SUM(ADDRESSES) AS TOTAL_ADDRESSES
    FROM base_all
    GROUP BY SYMBOL, CATEGORY
)

SELECT 
    DATEADD('day', -1, CURRENT_DATE()) AS DATE,
    ct.SYMBOL,
    ct.CATEGORY,
    ct.NUM_CHAINS,
    -- Supply metrics
    COALESCE(ct.TOTAL_STABLECOIN_SUPPLY, 0) AS TOTAL_STABLECOIN_SUPPLY,
    -- Percent of total supply
    CASE 
        WHEN ts.TOTAL_SUPPLY_ALL_CATEGORIES > 0 
        THEN (COALESCE(ct.TOTAL_STABLECOIN_SUPPLY, 0) / ts.TOTAL_SUPPLY_ALL_CATEGORIES) * 100
        ELSE 0
    END AS PERCENT_OF_TOTAL_SUPPLY,
    -- Address metrics
    COALESCE(ct.TOTAL_ADDRESSES, 0) AS TOTAL_ADDRESSES,
    -- Average supply per address
    CASE 
        WHEN COALESCE(ct.TOTAL_ADDRESSES, 0) > 0 
        THEN COALESCE(ct.TOTAL_STABLECOIN_SUPPLY, 0) / ct.TOTAL_ADDRESSES
        ELSE 0
    END AS AVG_SUPPLY_PER_ADDRESS,
    -- Median supply per address
    COALESCE(ms.MEDIAN_SUPPLY_PER_ADDRESS, 0) AS MEDIAN_SUPPLY_PER_ADDRESS
FROM by_category_totals ct
INNER JOIN total_supply ts
    ON ct.SYMBOL = ts.SYMBOL
LEFT JOIN median_supply_by_category ms
    ON ct.SYMBOL = ms.SYMBOL
    AND ct.CATEGORY = ms.CATEGORY
ORDER BY ct.SYMBOL, PERCENT_OF_TOTAL_SUPPLY DESC

