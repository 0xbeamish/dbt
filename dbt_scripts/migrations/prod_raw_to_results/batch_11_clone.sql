-- Batch 11: SYNTHETIX + COMMON
-- 0 clone statements (incremental + frozen-historical models only;
--   14 view-materialized + 5 active table-materialized models skipped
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


-- Verify this batch's 0 clones landed (batch-scoped — does not count
-- prior batches):
SELECT COUNT(*) AS cloned_table_count
FROM RESULTS.INFORMATION_SCHEMA.TABLES
WHERE ;
-- Expected count: 0 (or fewer if any source tables didn't exist; the
-- EXCEPTION handler logs those — check the warehouse's QUERY_HISTORY for
-- SYSTEM$LOG 'skip:' entries).
