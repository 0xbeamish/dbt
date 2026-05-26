-- Remaining protocols (26 DBs)
-- 31 clone statements (incremental + frozen-historical models only;
--   3 view-materialized + 40 active table-materialized models skipped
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
-- ⚠️  RE-RUN SAFETY: CREATE OR REPLACE TABLE overwrites existing tables. Do NOT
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
-- APTOS.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_APTOS_METRICS CLONE APTOS.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: APTOS.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_BY_DIMENSION.EZ_APTOS_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS CLONE APTOS.PROD_CORE.EZ_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: APTOS.PROD_CORE.EZ_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- BABYLON.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_BABYLON_METRICS CLONE BABYLON.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: BABYLON.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- BLUR.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_BLUR_METRICS CLONE BLUR.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: BLUR.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- CHILIZ.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_CHILIZ_METRICS CLONE CHILIZ.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: CHILIZ.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- DODO.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_DODO_METRICS CLONE DODO.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: DODO.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- ENS.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_ENS_METRICS CLONE ENS.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: ENS.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- ETHENA.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_ETHENA_METRICS CLONE ETHENA.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: ETHENA.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- GNOSIS.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_GNOSIS_METRICS CLONE GNOSIS.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: GNOSIS.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- GNOSISPAY.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_GNOSISPAY_MONTHLY_RETENTION CLONE GNOSISPAY.PROD_CORE.EZ_MONTHLY_RETENTION COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: GNOSISPAY.PROD_CORE.EZ_MONTHLY_RETENTION not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- HYPERLIQUID.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_HYPERLIQUID_METRICS CLONE HYPERLIQUID.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: HYPERLIQUID.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- JITO.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_JITO_METRICS CLONE JITO.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: JITO.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- MAPLE.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_MAPLE_METRICS CLONE MAPLE.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: MAPLE.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- NEAR.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_NEAR_METRICS CLONE NEAR.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: NEAR.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_BY_DIMENSION.EZ_NEAR_METRICS_BY_CATEGORY_V2 CLONE NEAR.PROD_CORE.EZ_METRICS_BY_CATEGORY_V2 COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: NEAR.PROD_CORE.EZ_METRICS_BY_CATEGORY_V2 not cloneable (' || SQLERRM || ')');
  END;
$$;
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_BY_DIMENSION.EZ_NEAR_METRICS_BY_SUBCATEGORY CLONE NEAR.PROD_CORE.EZ_METRICS_BY_SUBCATEGORY COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: NEAR.PROD_CORE.EZ_METRICS_BY_SUBCATEGORY not cloneable (' || SQLERRM || ')');
  END;
$$;
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_BY_DIMENSION.EZ_NEAR_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS CLONE NEAR.PROD_CORE.EZ_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: NEAR.PROD_CORE.EZ_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- OSTIUM.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_OSTIUM_METRICS CLONE OSTIUM.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: OSTIUM.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- OUTERLANDS.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_OUTERLANDS_METRICS CLONE OUTERLANDS.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: OUTERLANDS.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- PAXOS.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_PAXOS_METRICS CLONE PAXOS.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: PAXOS.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- PUMPFUN.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_PUMPFUN_METRICS CLONE PUMPFUN.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: PUMPFUN.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- RAYDIUM.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_RAYDIUM_METRICS CLONE RAYDIUM.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: RAYDIUM.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- REF_FINANCE.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_REF_FINANCE_METRICS CLONE REF_FINANCE.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: REF_FINANCE.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- SEI.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_SEI_METRICS CLONE SEI.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: SEI.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_BY_DIMENSION.EZ_SEI_METRICS_BY_CATEGORY_V2 CLONE SEI.PROD_CORE.EZ_METRICS_BY_CATEGORY_V2 COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: SEI.PROD_CORE.EZ_METRICS_BY_CATEGORY_V2 not cloneable (' || SQLERRM || ')');
  END;
$$;
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_BY_DIMENSION.EZ_SEI_METRICS_BY_CONTRACT_V2 CLONE SEI.PROD_CORE.EZ_METRICS_BY_CONTRACT_V2 COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: SEI.PROD_CORE.EZ_METRICS_BY_CONTRACT_V2 not cloneable (' || SQLERRM || ')');
  END;
$$;
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_BY_DIMENSION.EZ_SEI_METRICS_BY_SUBCATEGORY CLONE SEI.PROD_CORE.EZ_METRICS_BY_SUBCATEGORY COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: SEI.PROD_CORE.EZ_METRICS_BY_SUBCATEGORY not cloneable (' || SQLERRM || ')');
  END;
$$;
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_BY_DIMENSION.EZ_SEI_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS CLONE SEI.PROD_CORE.EZ_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: SEI.PROD_CORE.EZ_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- SPARK.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_SPARK_METRICS CLONE SPARK.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: SPARK.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- SYNTHETIX.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_SYNTHETIX_METRICS CLONE SYNTHETIX.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: SYNTHETIX.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- TOTAL.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_TOTAL_METRICS CLONE TOTAL.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: TOTAL.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- Verify this batch's 31 clones landed (batch-scoped — does not count
-- prior batches):
SELECT COUNT(*) AS cloned_table_count
FROM RESULTS.INFORMATION_SCHEMA.TABLES
WHERE (table_schema = 'EZ_METRICS' AND table_name IN ('EZ_APTOS_METRICS', 'EZ_BABYLON_METRICS', 'EZ_BLUR_METRICS', 'EZ_CHILIZ_METRICS', 'EZ_DODO_METRICS', 'EZ_ENS_METRICS', 'EZ_ETHENA_METRICS', 'EZ_GNOSISPAY_MONTHLY_RETENTION', 'EZ_GNOSIS_METRICS', 'EZ_HYPERLIQUID_METRICS', 'EZ_JITO_METRICS', 'EZ_MAPLE_METRICS', 'EZ_NEAR_METRICS', 'EZ_OSTIUM_METRICS', 'EZ_OUTERLANDS_METRICS', 'EZ_PAXOS_METRICS', 'EZ_PUMPFUN_METRICS', 'EZ_RAYDIUM_METRICS', 'EZ_REF_FINANCE_METRICS', 'EZ_SEI_METRICS', 'EZ_SPARK_METRICS', 'EZ_SYNTHETIX_METRICS', 'EZ_TOTAL_METRICS'))
   OR (table_schema = 'EZ_METRICS_BY_DIMENSION' AND table_name IN ('EZ_APTOS_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS', 'EZ_NEAR_METRICS_BY_CATEGORY_V2', 'EZ_NEAR_METRICS_BY_SUBCATEGORY', 'EZ_NEAR_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS', 'EZ_SEI_METRICS_BY_CATEGORY_V2', 'EZ_SEI_METRICS_BY_CONTRACT_V2', 'EZ_SEI_METRICS_BY_SUBCATEGORY', 'EZ_SEI_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS'));
-- Expected count: 31 (or fewer if any source tables didn't exist; the
-- EXCEPTION handler logs those — check the warehouse's QUERY_HISTORY for
-- SYSTEM$LOG 'skip:' entries).
