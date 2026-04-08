
-- ============================================================
-- ETHEREUM
-- ============================================================

-- Register clustering on parent tables
ALTER TABLE BRONZE.ETHEREUM.FACT_BLOCKS CLUSTER BY (block_date);
ALTER TABLE BRONZE.ETHEREUM.FACT_EVENTS CLUSTER BY (block_date);
ALTER TABLE SILVER.ETHEREUM.FACT_TRANSACTIONS CLUSTER BY (block_date);
ALTER TABLE BRONZE.ETHEREUM.FACT_TRACES CLUSTER BY (block_date);

-- Verify clustering convergence (target: average_depth < 5)
-- Run these periodically until converged:
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.ETHEREUM.FACT_BLOCKS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.ETHEREUM.FACT_EVENTS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('SILVER.ETHEREUM.FACT_TRANSACTIONS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.ETHEREUM.FACT_TRACES', '(block_date)');
