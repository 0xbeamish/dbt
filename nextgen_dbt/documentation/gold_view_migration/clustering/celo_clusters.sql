
-- ============================================================
-- CELO
-- ============================================================

-- Register clustering on parent tables
ALTER TABLE BRONZE.CELO.FACT_BLOCKS CLUSTER BY (block_date);
ALTER TABLE SILVER.CELO.FACT_EVENTS CLUSTER BY (block_date);
ALTER TABLE SILVER.CELO.FACT_TRANSACTIONS CLUSTER BY (block_date);
ALTER TABLE SILVER.CELO.FACT_TRACES CLUSTER BY (block_date);

-- Verify clustering convergence (target: average_depth < 5)
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.CELO.FACT_BLOCKS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('SILVER.CELO.FACT_EVENTS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('SILVER.CELO.FACT_TRANSACTIONS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('SILVER.CELO.FACT_TRACES', '(block_date)');
