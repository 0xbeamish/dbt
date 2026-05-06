
-- ============================================================
-- TEMPO
-- ============================================================

ALTER TABLE BRONZE.TEMPO.FACT_BLOCKS CLUSTER BY (block_date);
ALTER TABLE SILVER.TEMPO.FACT_EVENTS CLUSTER BY (block_date);
ALTER TABLE BRONZE.TEMPO.FACT_TRANSACTIONS CLUSTER BY (block_date);

-- Verify clustering convergence
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.TEMPO.FACT_BLOCKS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('SILVER.TEMPO.FACT_EVENTS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.TEMPO.FACT_TRANSACTIONS', '(block_date)');
