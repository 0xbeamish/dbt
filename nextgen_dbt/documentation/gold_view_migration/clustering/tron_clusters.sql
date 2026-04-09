
-- ============================================================
-- TRON
-- ============================================================

ALTER TABLE BRONZE.TRON.FACT_BLOCKS CLUSTER BY (block_date);
ALTER TABLE SILVER.TRON.FACT_EVENTS CLUSTER BY (block_date);
ALTER TABLE BRONZE.TRON.FACT_TRANSACTIONS CLUSTER BY (block_date);

-- Verify clustering convergence
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.TRON.FACT_BLOCKS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('SILVER.TRON.FACT_EVENTS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.TRON.FACT_TRANSACTIONS', '(block_date)');
