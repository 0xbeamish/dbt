-- Batch 10: UNISWAP - ZKSYNC
-- 4 clone statements (incremental + frozen-historical models only;
--   2 view-materialized + 23 active table-materialized models skipped
--   since dbt recreates them on first run after the migration)
--
-- Pre-populates RESULTS.EZ_METRICS_RAW.<TABLE> from <DB>.PROD_RAW.<LEGACY_TABLE>
-- BEFORE the dbt prod_raw → RESULTS.EZ_METRICS_RAW migration lands. After this
-- runs, the first dbt run on the migrated code will incrementally update the
-- cloned tables instead of cold-starting from empty.
--
-- Each clone is wrapped in EXCEPTION handling — a missing source table
-- (model never materialized, database long since dropped, etc.) is logged
-- and skipped rather than aborting the batch.
--
-- ⚠️  RE-RUN SAFETY: CREATE OR REPLACE TRANSIENT TABLE overwrites existing tables. Do NOT
--     re-run this script after the dbt migration has merged and a Dagster run
--     has updated RESULTS.EZ_METRICS_RAW.* — it would wipe fresh data and
--     re-clone from now-stale <DB>.PROD_RAW sources.

-- Set role + warehouse to whatever owns RESULTS.EZ_METRICS_RAW in this account.
-- The executing role must have CREATE TABLE on the schema; otherwise every clone
-- silently fails through the EXCEPTION handler and the script reports success.
-- USE ROLE <role>;
-- USE WAREHOUSE <warehouse>;
USE DATABASE RESULTS;

CREATE SCHEMA IF NOT EXISTS RESULTS.EZ_METRICS;
CREATE SCHEMA IF NOT EXISTS RESULTS.EZ_METRICS_BY_DIMENSION;
CREATE SCHEMA IF NOT EXISTS RESULTS.EZ_METRICS_RAW;


-- ============================================================
-- UNISWAP.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_UNISWAP_METRICS CLONE UNISWAP.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: UNISWAP.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- UNISWAP.PROD_RAW
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_RAW.FACT_UNISWAP_BLAST_TVL_BY_TOKEN CLONE UNISWAP.PROD_RAW.FACT_UNISWAP_BLAST_TVL_BY_TOKEN COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: UNISWAP.PROD_RAW.FACT_UNISWAP_BLAST_TVL_BY_TOKEN not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- WORMHOLE.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_WORMHOLE_METRICS CLONE WORMHOLE.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: WORMHOLE.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- ZKSYNC.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_ZKSYNC_METRICS CLONE ZKSYNC.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: ZKSYNC.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- Verify this batch's 4 clones landed (batch-scoped — does not count
-- prior batches):
SELECT COUNT(*) AS cloned_table_count
FROM RESULTS.INFORMATION_SCHEMA.TABLES
WHERE (table_schema = 'EZ_METRICS' AND table_name IN ('EZ_UNISWAP_METRICS', 'EZ_WORMHOLE_METRICS', 'EZ_ZKSYNC_METRICS'))
   OR (table_schema = 'EZ_METRICS_RAW' AND table_name IN ('FACT_UNISWAP_BLAST_TVL_BY_TOKEN'));
-- Expected count: 4 (or fewer if any source tables didn't exist; the
-- EXCEPTION handler logs those — check the warehouse's QUERY_HISTORY for
-- SYSTEM$LOG 'skip:' entries).
