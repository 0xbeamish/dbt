-- ============================================================
-- GOLD VIEW MIGRATION: Clustering Registration
-- ============================================================
-- Run the ALTER TABLE statements BEFORE deploying views
-- to ensure clustering is in place for day-1 performance.
--
-- After clustering converges (check with SYSTEM$CLUSTERING_INFORMATION),
-- merge the PR and run dbt to deploy the shadow views.
--
-- IMPORTANT: These statements only REGISTER clustering keys.
-- No tables are dropped. No Gold tables are modified.
-- ============================================================

-- Chains will be appended below by /convert-gold-to-views skill runs.

-- ============================================================
-- ETHEREUM
-- ============================================================

-- Register clustering on parent tables (Bronze)
ALTER TABLE BRONZE.ETHEREUM.FACT_BLOCKS CLUSTER BY (block_date);
ALTER TABLE BRONZE.ETHEREUM.FACT_EVENTS CLUSTER BY (block_date);
ALTER TABLE BRONZE.ETHEREUM.FACT_TRACES CLUSTER BY (block_date);

-- Register clustering on parent tables (Silver)
ALTER TABLE SILVER.ETHEREUM.FACT_TRANSACTIONS CLUSTER BY (block_date);

-- Verify clustering convergence (target: average_depth < 5)
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.ETHEREUM.FACT_BLOCKS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.ETHEREUM.FACT_EVENTS', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('BRONZE.ETHEREUM.FACT_TRACES', '(block_date)');
-- SELECT SYSTEM$CLUSTERING_INFORMATION('SILVER.ETHEREUM.FACT_TRANSACTIONS', '(block_date)');
