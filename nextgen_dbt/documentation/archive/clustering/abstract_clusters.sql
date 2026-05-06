
-- ============================================================
-- ABSTRACT
-- ============================================================

-- Register clustering on parent tables
ALTER TABLE BRONZE.ABSTRACT.FACT_BLOCKS CLUSTER BY (block_date);
ALTER TABLE SILVER.ABSTRACT.FACT_EVENTS CLUSTER BY (block_date);
ALTER TABLE BRONZE.ABSTRACT.FACT_TRANSACTIONS CLUSTER BY (block_date);

-- Verify clustering convergence (target: average_depth < 5)
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.ABSTRACT.FACT_BLOCKS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('SILVER.ABSTRACT.FACT_EVENTS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.ABSTRACT.FACT_TRANSACTIONS', '(block_date)');
