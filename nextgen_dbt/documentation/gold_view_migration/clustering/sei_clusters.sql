
-- ============================================================
-- SEI
-- ============================================================

ALTER TABLE BRONZE.SEI.FACT_BLOCKS CLUSTER BY (block_date);
ALTER TABLE BRONZE.SEI.FACT_EVENTS CLUSTER BY (block_date);
ALTER TABLE BRONZE.SEI.FACT_TRANSACTIONS CLUSTER BY (block_date);
ALTER TABLE BRONZE.SEI.FACT_TRACES CLUSTER BY (block_date);

-- Verify clustering convergence (target: average_depth < 5)
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.SEI.FACT_BLOCKS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.SEI.FACT_EVENTS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.SEI.FACT_TRANSACTIONS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.SEI.FACT_TRACES', '(block_date)');
