-- Batch 6: GOLDFINCH - LIQUITY
-- 10 clone statements (incremental + frozen-historical models only;
--   1 view-materialized + 61 active table-materialized models skipped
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
-- GOLDFINCH.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_GOLDFINCH_METRICS CLONE GOLDFINCH.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: GOLDFINCH.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- HYPEREVM.PROD_RAW
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_RAW.EZ_HYPEREVM_FUNDAMENTALS_BY_TOKEN CLONE HYPEREVM.PROD_RAW.EZ_FUNDAMENTALS_BY_TOKEN COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: HYPEREVM.PROD_RAW.EZ_FUNDAMENTALS_BY_TOKEN not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- HYPEREVM.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_BY_DIMENSION.EZ_HYPEREVM_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS CLONE HYPEREVM.PROD_CORE.EZ_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: HYPEREVM.PROD_CORE.EZ_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- JUPITER.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_JUPITER_METRICS CLONE JUPITER.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: JUPITER.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- KALSHI.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_KALSHI_METRICS CLONE KALSHI.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: KALSHI.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- KALSHI.PROD_RAW
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_RAW.FACT_KALSHI_TRADES CLONE KALSHI.PROD_RAW.FACT_KALSHI_TRADES COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: KALSHI.PROD_RAW.FACT_KALSHI_TRADES not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- LIDO.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_LIDO_METRICS CLONE LIDO.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: LIDO.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- LIDO.PROD_RAW
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_RAW.FACT_LIDO_FEES_REVS_EXPENSES CLONE LIDO.PROD_RAW.FACT_FEES_REVS_EXPENSES COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: LIDO.PROD_RAW.FACT_FEES_REVS_EXPENSES not cloneable (' || SQLERRM || ')');
  END;
$$;
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS_RAW.FACT_LIDO_DAU_TXNS CLONE LIDO.PROD_RAW.FACT_LIDO_DAU_TXNS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: LIDO.PROD_RAW.FACT_LIDO_DAU_TXNS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- ============================================================
-- LIQUITY.PROD_CORE
-- ============================================================
EXECUTE IMMEDIATE $$
  BEGIN
    CREATE OR REPLACE TRANSIENT TABLE RESULTS.EZ_METRICS.EZ_LIQUITY_METRICS CLONE LIQUITY.PROD_CORE.EZ_METRICS COPY GRANTS;
  EXCEPTION WHEN OTHER THEN
    SYSTEM$LOG('warn', 'skip: LIQUITY.PROD_CORE.EZ_METRICS not cloneable (' || SQLERRM || ')');
  END;
$$;

-- Verify this batch's 10 clones landed (batch-scoped — does not count
-- prior batches):
SELECT COUNT(*) AS cloned_table_count
FROM RESULTS.INFORMATION_SCHEMA.TABLES
WHERE (table_schema = 'EZ_METRICS' AND table_name IN ('EZ_GOLDFINCH_METRICS', 'EZ_JUPITER_METRICS', 'EZ_KALSHI_METRICS', 'EZ_LIDO_METRICS', 'EZ_LIQUITY_METRICS'))
   OR (table_schema = 'EZ_METRICS_BY_DIMENSION' AND table_name IN ('EZ_HYPEREVM_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS'))
   OR (table_schema = 'EZ_METRICS_RAW' AND table_name IN ('EZ_HYPEREVM_FUNDAMENTALS_BY_TOKEN', 'FACT_KALSHI_TRADES', 'FACT_LIDO_DAU_TXNS', 'FACT_LIDO_FEES_REVS_EXPENSES'));
-- Expected count: 10 (or fewer if any source tables didn't exist; the
-- EXCEPTION handler logs those — check the warehouse's QUERY_HISTORY for
-- SYSTEM$LOG 'skip:' entries).
