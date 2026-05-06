
-- ============================================================
-- PLUME
-- ============================================================

-- Register clustering on parent tables
ALTER TABLE BRONZE.PLUME.FACT_BLOCKS CLUSTER BY (block_date);
ALTER TABLE SILVER.PLUME.FACT_EVENTS CLUSTER BY (block_date);
ALTER TABLE BRONZE.PLUME.FACT_TRANSACTIONS CLUSTER BY (block_date);

-- Verify clustering convergence (target: average_depth < 5)
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.PLUME.FACT_BLOCKS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('SILVER.PLUME.FACT_EVENTS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.PLUME.FACT_TRANSACTIONS', '(block_date)');
