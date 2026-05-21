-- Batch 5: CONVEX - GMX
-- 17 clone statements (incremental + frozen-historical models only;
--   7 view-materialized + 53 active table-materialized models skipped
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
-- CONVEX.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_CONVEX_METRICS CLONE CONVEX.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: CONVEX.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- CURVE.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_CURVE_METRICS CLONE CURVE.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: CURVE.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- DYDX_V4.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_DYDX_V4_METRICS CLONE DYDX_V4.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: DYDX_V4.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- EIGENLAYER.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_EIGENLAYER_METRICS CLONE EIGENLAYER.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: EIGENLAYER.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- ENZYME.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_ENZYME_METRICS CLONE ENZYME.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: ENZYME.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- ETHEREUM.PROD_RAW
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_RAW.DIM_ETHEREUM_CONTRACT_ADDRESSES CLONE ETHEREUM.PROD_RAW.DIM_CONTRACT_ADDRESSES COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: ETHEREUM.PROD_RAW.DIM_CONTRACT_ADDRESSES not cloneable (' || SQLERRM || ')');
  END;
$$;
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_RAW.EZ_ETHEREUM_ADJUSTED_DAU CLONE ETHEREUM.PROD_RAW.EZ_ADJUSTED_DAU COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: ETHEREUM.PROD_RAW.EZ_ADJUSTED_DAU not cloneable (' || SQLERRM || ')');
  END;
$$;
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_RAW.EZ_ETHEREUM_BLOCKS CLONE ETHEREUM.PROD_RAW.EZ_BLOCKS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: ETHEREUM.PROD_RAW.EZ_BLOCKS not cloneable (' || SQLERRM || ')');
  END;
$$;
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_RAW.EZ_ETHEREUM_AVG_TX_VALUE CLONE ETHEREUM.PROD_RAW.EZ_ETHEREUM_AVG_TX_VALUE COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: ETHEREUM.PROD_RAW.EZ_ETHEREUM_AVG_TX_VALUE not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- ETHEREUM.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_ETHEREUM_METRICS CLONE ETHEREUM.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: ETHEREUM.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_BY_DIMENSION.EZ_ETHEREUM_METRICS_BY_CATEGORY_V2 CLONE ETHEREUM.PROD_CORE.EZ_METRICS_BY_CATEGORY_V2 COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: ETHEREUM.PROD_CORE.EZ_METRICS_BY_CATEGORY_V2 not cloneable (' || SQLERRM || ')');
  END;
$$;
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_BY_DIMENSION.EZ_ETHEREUM_METRICS_BY_SUBCATEGORY CLONE ETHEREUM.PROD_CORE.EZ_METRICS_BY_SUBCATEGORY COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: ETHEREUM.PROD_CORE.EZ_METRICS_BY_SUBCATEGORY not cloneable (' || SQLERRM || ')');
  END;
$$;
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_BY_DIMENSION.EZ_ETHEREUM_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS CLONE ETHEREUM.PROD_CORE.EZ_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: ETHEREUM.PROD_CORE.EZ_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS not cloneable (' || SQLERRM || ')');
  END;
$$;
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_BY_DIMENSION.EZ_ETHEREUM_STABLECOIN_METRICS_BY_CURRENCY CLONE ETHEREUM.PROD_CORE.EZ_STABLECOIN_METRICS_BY_CURRENCY COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: ETHEREUM.PROD_CORE.EZ_STABLECOIN_METRICS_BY_CURRENCY not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- ETHEREUM.PROD_RAW
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_RAW.EZ_ETHEREUM_TOKEN_TRANSFERS CLONE ETHEREUM.PROD_RAW.EZ_TOKEN_TRANSFERS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: ETHEREUM.PROD_RAW.EZ_TOKEN_TRANSFERS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- FRAX.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_FRAX_METRICS CLONE FRAX.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: FRAX.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- GMX.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_GMX_METRICS CLONE GMX.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: GMX.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- Verify this batch's 17 clones landed (batch-scoped — does not count
-- prior batches):
SELECT COUNT(*) AS cloned_table_count
FROM RESULTS.INFORMATION_SCHEMA.TABLES
WHERE (table_schema = 'EZ_METRICS' AND table_name IN ('EZ_CONVEX_METRICS', 'EZ_CURVE_METRICS', 'EZ_DYDX_V4_METRICS', 'EZ_EIGENLAYER_METRICS', 'EZ_ENZYME_METRICS', 'EZ_ETHEREUM_METRICS', 'EZ_FRAX_METRICS', 'EZ_GMX_METRICS'))
   OR (table_schema = 'EZ_METRICS_BY_DIMENSION' AND table_name IN ('EZ_ETHEREUM_METRICS_BY_CATEGORY_V2', 'EZ_ETHEREUM_METRICS_BY_SUBCATEGORY', 'EZ_ETHEREUM_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS', 'EZ_ETHEREUM_STABLECOIN_METRICS_BY_CURRENCY'))
   OR (table_schema = 'EZ_METRICS_RAW' AND table_name IN ('DIM_ETHEREUM_CONTRACT_ADDRESSES', 'EZ_ETHEREUM_ADJUSTED_DAU', 'EZ_ETHEREUM_AVG_TX_VALUE', 'EZ_ETHEREUM_BLOCKS', 'EZ_ETHEREUM_TOKEN_TRANSFERS'));
-- Expected count: 17 (or fewer if any source tables didn't exist; the
-- EXCEPTION handler logs those — check the warehouse's QUERY_HISTORY for
-- SYSTEM$LOG 'skip:' entries).
