# Validation Query: Last 30 Days Summary

This query validates pricing for the last 30 days and summarizes differences by date to identify patterns.

## Summary by Date (Last 30 Days)

**Note**: This query uses a simpler approach without LATERAL joins to avoid subquery compilation issues. See "Alternative: Simpler Approach" below for the recommended query.

## Recommended: Simpler Approach Using UNION ALL

This approach avoids LATERAL joins and complex subqueries:

```sql
-- Generate date series
WITH date_series AS (
    SELECT DATEADD('day', -ROW_NUMBER() OVER (ORDER BY SEQ4()), TO_DATE(SYSDATE())) AS date
    FROM TABLE(GENERATOR(ROWCOUNT => 30))
),

-- Legacy prices for all dates
legacy_all_dates AS (
    SELECT 
        h.date,
        m.chain,
        m.contract_address,
        h.coingecko_id,
        h.shifted_token_price_usd AS price,
        m.decimals,
        m.symbol
    FROM pc_dbt_db.prod.fact_coingecko_token_date_adjusted_gold h
    INNER JOIN pc_dbt_db.prod.dim_coingecko_token_map m
        ON h.coingecko_id = m.coingecko_token_id
    WHERE h.date >= DATEADD('day', -30, TO_DATE(SYSDATE()))
    
    UNION ALL
    
    -- Legacy latest snapshot (for yesterday and today)
    SELECT 
        DATEADD('day', -1, TO_DATE(SYSDATE())) AS date,
        m.chain,
        m.contract_address,
        r.token_id AS coingecko_id,
        r.token_current_price AS price,
        m.decimals,
        m.symbol
    FROM pc_dbt_db.prod.fact_coingecko_token_realtime_data r
    INNER JOIN pc_dbt_db.prod.dim_coingecko_token_map m
        ON r.token_id = m.coingecko_token_id
    WHERE r.date >= DATEADD('day', -1, TO_DATE(SYSDATE()))
        AND DATEADD('day', -1, TO_DATE(SYSDATE())) >= DATEADD('day', -30, TO_DATE(SYSDATE()))
    
    UNION ALL
    
    SELECT 
        TO_DATE(SYSDATE()) AS date,
        m.chain,
        m.contract_address,
        r.token_id AS coingecko_id,
        r.token_current_price AS price,
        m.decimals,
        m.symbol
    FROM pc_dbt_db.prod.fact_coingecko_token_realtime_data r
    INNER JOIN pc_dbt_db.prod.dim_coingecko_token_map m
        ON r.token_id = m.coingecko_token_id
    WHERE r.date >= DATEADD('day', -1, TO_DATE(SYSDATE()))
        AND TO_DATE(SYSDATE()) >= DATEADD('day', -30, TO_DATE(SYSDATE()))
),

-- NextGen prices for all dates
nextgen_all_dates AS (
    SELECT 
        date,
        chain,
        contract_address,
        price,
        decimals,
        symbol
    FROM GOLD.DIMENSIONS.dim_daily_chain_token_prices
    WHERE date >= DATEADD('day', -30, TO_DATE(SYSDATE()))
),

-- Compare and categorize differences
differences_by_date AS (
    SELECT 
        COALESCE(legacy.date, nextgen.date) AS date,
        COALESCE(legacy.chain, nextgen.chain) AS chain,
        COALESCE(legacy.contract_address, nextgen.contract_address) AS contract_address,
        CASE 
            WHEN legacy.date IS NOT NULL AND nextgen.date IS NULL THEN 'MISSING_IN_NEXTGEN'
            WHEN nextgen.date IS NOT NULL AND legacy.date IS NULL THEN 'MISSING_IN_LEGACY'
            WHEN ABS(COALESCE(legacy.price, 0) - COALESCE(nextgen.price, 0)) > 0.0001 THEN 'PRICE_MISMATCH'
            WHEN legacy.decimals != nextgen.decimals OR legacy.symbol != nextgen.symbol THEN 'METADATA_MISMATCH'
            ELSE 'MATCH'
        END AS difference_type,
        legacy.price AS legacy_price,
        nextgen.price AS nextgen_price,
        ABS(COALESCE(legacy.price, 0) - COALESCE(nextgen.price, 0)) AS price_diff
    FROM legacy_all_dates legacy
    FULL OUTER JOIN nextgen_all_dates nextgen
        ON legacy.date = nextgen.date
        AND legacy.chain = nextgen.chain
        AND LOWER(legacy.contract_address) = LOWER(nextgen.contract_address)
    WHERE COALESCE(legacy.date, nextgen.date) >= DATEADD('day', -30, TO_DATE(SYSDATE()))
)

-- Summary by date
SELECT 
    date,
    COUNT(DISTINCT CASE WHEN difference_type = 'MATCH' THEN chain || '|' || contract_address END) AS matching_count,
    COUNT(DISTINCT CASE WHEN difference_type = 'MISSING_IN_NEXTGEN' THEN chain || '|' || contract_address END) AS missing_in_nextgen_count,
    COUNT(DISTINCT CASE WHEN difference_type = 'MISSING_IN_LEGACY' THEN chain || '|' || contract_address END) AS missing_in_legacy_count,
    COUNT(DISTINCT CASE WHEN difference_type = 'PRICE_MISMATCH' THEN chain || '|' || contract_address END) AS price_mismatch_count,
    COUNT(DISTINCT CASE WHEN difference_type = 'METADATA_MISMATCH' THEN chain || '|' || contract_address END) AS metadata_mismatch_count,
    AVG(CASE WHEN difference_type = 'PRICE_MISMATCH' THEN price_diff END) AS avg_price_diff,
    MAX(CASE WHEN difference_type = 'PRICE_MISMATCH' THEN price_diff END) AS max_price_diff,
    -- Total rows for context
    COUNT(DISTINCT CASE WHEN legacy_price IS NOT NULL THEN chain || '|' || contract_address END) AS legacy_total,
    COUNT(DISTINCT CASE WHEN nextgen_price IS NOT NULL THEN chain || '|' || contract_address END) AS nextgen_total
FROM differences_by_date
GROUP BY date
ORDER BY date DESC;
```

## Focus on Recent Dates (Last 7 Days)

```sql
-- Same query as above, but change:
WHERE date >= DATEADD('day', -7, TO_DATE(SYSDATE()))
-- And in date_series:
FROM TABLE(GENERATOR(ROWCOUNT => 7))
```

## Notes

- **Date Range**: Last 30 days (adjustable)
- **Price Tolerance**: 0.0001 (configurable)
- **Categories**: 
  - `MATCH`: Same price (within tolerance), same metadata
  - `MISSING_IN_NEXTGEN`: In legacy but not NextGen
  - `MISSING_IN_LEGACY`: In NextGen but not legacy (expected due to removed filters)
  - `PRICE_MISMATCH`: Same row exists but prices differ
  - `METADATA_MISMATCH`: Same row exists but decimals/symbol differ

## Expected Patterns

- **Historical dates (30+ days ago)**: Should have high match rates (mostly from `fact_coingecko_token_date_adjusted_gold`)
- **Recent dates (last 2 days)**: May have more differences due to latest snapshot handling
- **Yesterday (2025-12-07)**: Likely has issues because:
  - Uses `fact_coingecko_token_realtime_data` with date assignment logic
  - NextGen may handle latest snapshot differently
  - Timing of data extraction may differ

## Next Steps

Once you identify which dates have issues:
1. Run the single-date validation query for problematic dates
2. Check bronze-level comparison for those dates
3. Investigate latest snapshot handling for recent dates

