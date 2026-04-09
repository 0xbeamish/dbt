
-- ============================================================
-- OPTIMISM
-- ============================================================

-- Register clustering on parent tables
ALTER TABLE BRONZE.OPTIMISM.FACT_BLOCKS CLUSTER BY (block_date);
ALTER TABLE SILVER.OPTIMISM.FACT_EVENTS CLUSTER BY (block_date);
ALTER TABLE BRONZE.OPTIMISM.FACT_TRANSACTIONS CLUSTER BY (block_date);
ALTER TABLE BRONZE.OPTIMISM.FACT_TRACES CLUSTER BY (block_date);

-- Verify clustering convergence (target: average_depth < 5)
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.OPTIMISM.FACT_BLOCKS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('SILVER.OPTIMISM.FACT_EVENTS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.OPTIMISM.FACT_TRANSACTIONS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.OPTIMISM.FACT_TRACES', '(block_date)');
