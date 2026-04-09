
-- ============================================================
-- CODEX
-- ============================================================

-- Register clustering on parent tables
ALTER TABLE BRONZE.CODEX.FACT_BLOCKS CLUSTER BY (block_date);
ALTER TABLE SILVER.CODEX.FACT_EVENTS CLUSTER BY (block_date);
ALTER TABLE BRONZE.CODEX.FACT_TRANSACTIONS CLUSTER BY (block_date);
ALTER TABLE SILVER.CODEX.FACT_TRACES CLUSTER BY (block_date);

-- Verify clustering convergence (target: average_depth < 5)
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.CODEX.FACT_BLOCKS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('SILVER.CODEX.FACT_EVENTS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.CODEX.FACT_TRANSACTIONS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('SILVER.CODEX.FACT_TRACES', '(block_date)');
