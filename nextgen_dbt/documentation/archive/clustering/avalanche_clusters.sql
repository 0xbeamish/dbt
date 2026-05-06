
-- ============================================================
-- AVALANCHE
-- ============================================================

-- Register clustering on parent tables
ALTER TABLE BRONZE.AVALANCHE.FACT_BLOCKS CLUSTER BY (block_date);
ALTER TABLE BRONZE.AVALANCHE.FACT_EVENTS CLUSTER BY (block_date);
ALTER TABLE BRONZE.AVALANCHE.FACT_TRANSACTIONS CLUSTER BY (block_date);
ALTER TABLE BRONZE.AVALANCHE.FACT_TRACES CLUSTER BY (block_date);

-- Verify clustering convergence (target: average_depth < 5)
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.AVALANCHE.FACT_BLOCKS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.AVALANCHE.FACT_EVENTS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.AVALANCHE.FACT_TRANSACTIONS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.AVALANCHE.FACT_TRACES', '(block_date)');
