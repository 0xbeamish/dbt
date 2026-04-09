
-- ============================================================
-- LINEA
-- ============================================================

-- Register clustering on parent tables
ALTER TABLE BRONZE.LINEA.FACT_BLOCKS CLUSTER BY (block_date);
ALTER TABLE SILVER.LINEA.FACT_EVENTS CLUSTER BY (block_date);
ALTER TABLE BRONZE.LINEA.FACT_TRANSACTIONS CLUSTER BY (block_date);
ALTER TABLE SILVER.LINEA.FACT_TRACES CLUSTER BY (block_date);

-- Verify clustering convergence (target: average_depth < 5)
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.LINEA.FACT_BLOCKS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('SILVER.LINEA.FACT_EVENTS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.LINEA.FACT_TRANSACTIONS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('SILVER.LINEA.FACT_TRACES', '(block_date)');
