
-- ============================================================
-- ZKSYNC
-- ============================================================

ALTER TABLE BRONZE.ZKSYNC.FACT_BLOCKS CLUSTER BY (block_date);
ALTER TABLE BRONZE.ZKSYNC.FACT_EVENTS CLUSTER BY (block_date);
ALTER TABLE BRONZE.ZKSYNC.FACT_TRANSACTIONS CLUSTER BY (block_date);
ALTER TABLE BRONZE.ZKSYNC.FACT_TRACES CLUSTER BY (block_date);

-- Verify clustering convergence (target: average_depth < 5)
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.ZKSYNC.FACT_BLOCKS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.ZKSYNC.FACT_EVENTS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.ZKSYNC.FACT_TRANSACTIONS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.ZKSYNC.FACT_TRACES', '(block_date)');
