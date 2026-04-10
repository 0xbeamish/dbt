---
name: validate-gold-view-migration
description: Validate Gold-to-view migration for a chain — checks clustering convergence, row count parity, data parity, query performance, and UNION ALL compatibility. Sits between /convert-gold-to-views and /cutover-gold-views.
argument-hint: "<chain_name> (e.g., ethereum, arbitrum, linea)"
---

# Validate Gold View Migration

Run after `/convert-gold-to-views <chain>` and before `/cutover-gold-views <chain>`. Validates that the shadow VW views are safe to promote to production by checking clustering, data correctness, and query performance.

**Prerequisites:**
- VW shadow model files exist in the repo (created by `/convert-gold-to-views`)
- Parent clustering ALTER TABLE has been executed (from `gold_view_migration/clustering/<chain>_clusters.sql`)
- Clustering has had time to converge (typically 1-4 hours depending on table size)

**Note:** VW views do NOT need to be deployed to Snowflake before running this skill — Step 1 checks and deploys them automatically if missing.

## Step 1: Discover Models and Parents

Find VW models for the chain:

```bash
ls nextgen_dbt/models/chains/evm/<chain>/*/gold/gold_<chain>_*_vw.sql
```

For each VW model, read it and extract:
- **Fact type** (events, blocks, transactions, traces)
- **Parent ref** — the `{{ ref("...") }}` target (bronze or silver model)
- **Parent database** — `BRONZE` or `SILVER` (read from the parent model's config)

Also confirm the existing Gold table models are untouched by checking their `materialized` is still `incremental`.

### Check if VW views exist in Snowflake

Query Snowflake to see which VW views are already deployed:

```sql
SELECT table_name, table_type
FROM GOLD.INFORMATION_SCHEMA.TABLES
WHERE table_schema = '<CHAIN_UPPER>' AND table_name LIKE '%VW'
ORDER BY table_name;
```

**If any VW views are missing**, deploy them before proceeding:

```bash
cd ~/dbt/nextgen_dbt && source syncenv
dbt run -s gold_<chain>_events_vw gold_<chain>_blocks_vw gold_<chain>_transactions_vw gold_<chain>_traces_vw --target prod
```

Views are instant to create (no data, no compute). Only deploy the missing ones.

Build a reference table:

| Fact Type | Gold Table | VW View | Parent Table |
|-----------|-----------|---------|-------------|
| events | `GOLD.<CHAIN>.FACT_EVENTS` | `GOLD.<CHAIN>.FACT_EVENTS_VW` | `BRONZE.<CHAIN>.FACT_EVENTS` |
| ... | ... | ... | ... |

## Step 2: Check Clustering Convergence

For each parent table, query clustering depth. Use `/snowflake-query` or snowsql:

```sql
SELECT SYSTEM$CLUSTERING_INFORMATION('<DATABASE>.<CHAIN_UPPER>.FACT_<TYPE>', '(block_date)');
```

Parse the JSON result and extract:
- `average_depth` — **target: < 5** (Gold tables typically achieve 1-4)
- `average_overlaps`
- `notes.fraction_of_constant_partitions` (percentage of well-clustered partitions)

**Pass criteria:**
- `average_depth < 5` for all parent tables
- If any table fails, report it but continue validation — note which tables need more time

**If clustering hasn't been registered yet** (returns error or very high depth), stop and report:
> "Parent table clustering not registered or not converged. Run the ALTER TABLE statements from `gold_view_migration/clustering/<chain>_clusters.sql` first, then wait for convergence."

## Step 3: Row Count Parity

Compare total row counts between Gold table and VW view for each fact type:

```sql
SELECT
    'gold_table' AS source,
    COUNT(*) AS row_count
FROM GOLD.<CHAIN_UPPER>.FACT_<TYPE>

UNION ALL

SELECT
    'vw_view' AS source,
    COUNT(*) AS row_count
FROM GOLD.<CHAIN_UPPER>.FACT_<TYPE>_VW;
```

Also compare date-bounded counts for the most recent 7 days:

```sql
SELECT
    source,
    block_date,
    COUNT(*) AS row_count
FROM (
    SELECT 'gold_table' AS source, block_date FROM GOLD.<CHAIN_UPPER>.FACT_<TYPE> WHERE block_date >= CURRENT_DATE - 7
    UNION ALL
    SELECT 'vw_view' AS source, block_date FROM GOLD.<CHAIN_UPPER>.FACT_<TYPE>_VW WHERE block_date >= CURRENT_DATE - 7
)
GROUP BY source, block_date
ORDER BY block_date DESC, source
LIMIT 30;
```

**Pass criteria:**
- Total row counts match exactly (0 difference)
- Per-date counts match for all 7 days
- If VW has MORE rows than Gold, it likely means Gold's incremental hasn't caught up — not a failure, note the lag

## Step 4: Data Parity (Sample Comparison)

For each fact type, compare actual data on a sample date. Pick a date ~30 days back (to avoid lookback edge effects):

```sql
WITH gold AS (
    SELECT * FROM GOLD.<CHAIN_UPPER>.FACT_<TYPE>
    WHERE block_date = CURRENT_DATE - 30
),
vw AS (
    SELECT * FROM GOLD.<CHAIN_UPPER>.FACT_<TYPE>_VW
    WHERE block_date = CURRENT_DATE - 30
)
SELECT
    (SELECT COUNT(*) FROM gold) AS gold_count,
    (SELECT COUNT(*) FROM vw) AS vw_count,
    (SELECT COUNT(*) FROM gold MINUS SELECT COUNT(*) FROM vw) AS gold_only,
    (SELECT COUNT(*) FROM vw MINUS SELECT COUNT(*) FROM gold) AS vw_only;
```

For a deeper check, compare by hash on key columns. Use the fact type's unique key columns:
- **events**: `transaction_hash, event_index`
- **blocks**: `block_number`
- **transactions**: `transaction_hash`
- **traces**: `transaction_hash, trace_index`

```sql
SELECT
    source,
    COUNT(*) AS row_count,
    COUNT(DISTINCT source_row_hash) AS distinct_hashes
FROM (
    SELECT 'gold_table' AS source, source_row_hash
    FROM GOLD.<CHAIN_UPPER>.FACT_<TYPE>
    WHERE block_date = CURRENT_DATE - 30

    UNION ALL

    SELECT 'vw_view' AS source, source_row_hash
    FROM GOLD.<CHAIN_UPPER>.FACT_<TYPE>_VW
    WHERE block_date = CURRENT_DATE - 30
)
GROUP BY source;
```

**Pass criteria:**
- Row counts match on sample date
- `source_row_hash` distinct counts match (same data content)
- Zero rows in gold_only / vw_only

**Column exclusion:** `updated_at` and `ingested_at` will legitimately differ:
- Gold table: timestamp from last incremental write
- VW view: `current_timestamp()` at query time (for `updated_at`), parent's `ingested_at`

These differences are expected and not a failure. The proof doc confirms `updated_at` is overwritten by the unified table anyway.

## Step 5: Query Performance Comparison

**This step is mandatory — do not skip it.** Performance regression is the primary risk of the Gold-to-views migration.

Focus on **events** (largest fact type per chain). Run two tests: recent 3-day and historical 3-day. Use `NEXTGEN_<CHAIN>_SMALL` warehouse (or `NEXTGEN_ETHEREUM_SMALL` for batch runs).

### Cache Isolation (Critical)

Gold and VW queries MUST run as **separate Snowflake statements** — never in the same UNION ALL. Within a single statement, Snowflake shares micro-partition cache between subqueries, making VW appear artificially faster.

Between Gold and VW runs, **suspend and resume the warehouse** to clear the local SSD cache:

```sql
ALTER WAREHOUSE <WH> SUSPEND;
ALTER WAREHOUSE <WH> RESUME;
```

### Single-Chain Mode

Run 4 separate queries with cache clears between Gold and VW:

```sql
-- 1. Gold recent (after cache clear)
SELECT COUNT(*) FROM GOLD.<CHAIN_UPPER>.FACT_EVENTS WHERE block_date >= CURRENT_DATE - 3;

-- 2. VW recent (after cache clear)
SELECT COUNT(*) FROM GOLD.<CHAIN_UPPER>.FACT_EVENTS_VW WHERE block_date >= CURRENT_DATE - 3;

-- 3. Gold historical (after cache clear)
SELECT COUNT(*) FROM GOLD.<CHAIN_UPPER>.FACT_EVENTS WHERE block_date BETWEEN CURRENT_DATE - 183 AND CURRENT_DATE - 180;

-- 4. VW historical (after cache clear)
SELECT COUNT(*) FROM GOLD.<CHAIN_UPPER>.FACT_EVENTS_VW WHERE block_date BETWEEN CURRENT_DATE - 183 AND CURRENT_DATE - 180;
```

### Batch Mode (Multiple Chains)

When validating many chains at once, batch all Gold queries into one UNION ALL and all VW queries into a separate UNION ALL. Each batch is one Snowflake statement. Run them as 4 separate statements with cache clears:

```sql
-- Statement 1: ALL Gold recent (after cache clear)
ALTER WAREHOUSE <WH> SUSPEND;
ALTER WAREHOUSE <WH> RESUME;
SELECT '<chain1>' as chain, COUNT(*) as cnt FROM GOLD.<CHAIN1>.FACT_EVENTS WHERE block_date >= CURRENT_DATE - 3
UNION ALL SELECT '<chain2>', COUNT(*) FROM GOLD.<CHAIN2>.FACT_EVENTS WHERE block_date >= CURRENT_DATE - 3
-- ... all chains
ORDER BY chain;

-- Statement 2: ALL VW recent (after cache clear)
ALTER WAREHOUSE <WH> SUSPEND;
ALTER WAREHOUSE <WH> RESUME;
SELECT '<chain1>' as chain, COUNT(*) as cnt FROM GOLD.<CHAIN1>.FACT_EVENTS_VW WHERE block_date >= CURRENT_DATE - 3
UNION ALL SELECT '<chain2>', COUNT(*) FROM GOLD.<CHAIN2>.FACT_EVENTS_VW WHERE block_date >= CURRENT_DATE - 3
-- ... all chains
ORDER BY chain;

-- Statement 3: ALL Gold historical (after cache clear) — same pattern, BETWEEN CURRENT_DATE - 183 AND CURRENT_DATE - 180
-- Statement 4: ALL VW historical (after cache clear) — same pattern
```

Compare total elapsed time for Statement 1 vs 2 (recent) and Statement 3 vs 4 (historical). The UNION ALL within each statement is safe because all subqueries hit the same source type (all Gold or all VW).

### Partition Scan Verification

After running benchmarks, check `ACCOUNT_USAGE.QUERY_HISTORY` for bytes scanned and partition metrics. This has ~45min latency — run benchmarks early, check later:

```sql
SELECT LEFT(query_text, 80) AS query_snippet,
       ROUND(bytes_scanned / 1e9, 2) AS gb_scanned,
       ROUND(total_elapsed_time / 1000, 2) AS elapsed_sec,
       partitions_scanned,
       partitions_total,
       ROUND(partitions_scanned / NULLIF(partitions_total, 0) * 100, 1) AS pct_scanned
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE start_time >= DATEADD('hours', -2, CURRENT_TIMESTAMP())
  AND warehouse_name = '<WAREHOUSE>'
  AND query_text ILIKE '%FACT_EVENTS%'
  AND query_text NOT ILIKE '%ACCOUNT_USAGE%'
  AND query_type = 'SELECT'
ORDER BY start_time DESC
LIMIT 10;
```

### Pass Criteria

- **Elapsed time:** VW within **2x** of Gold for both recent and historical
- **Bytes scanned:** VW within **2x** of Gold (when available from query history)
- **Partition pruning:** `pct_scanned` should be similar between Gold and VW — if VW scans >5x more partitions, clustering hasn't converged
- If historical VW is >5x Gold, clustering hasn't converged — flag as **blocking**

## Step 6: UNION ALL Compilation Check

Verify the unified model compiles correctly with VW models present:

```bash
cd ~/dbt/nextgen_dbt && source syncenv
dbt compile -s fact_evm_events fact_evm_blocks fact_evm_transactions fact_evm_traces
```

Check the compiled SQL to confirm:
1. The UNION ALL branch for this chain still references `gold_<chain>_<type>` (not the VW model)
2. No compilation errors from the VW models coexisting

Also compile the VW models themselves to confirm they're valid:

```bash
dbt compile -s gold_<chain>_events_vw gold_<chain>_blocks_vw gold_<chain>_transactions_vw gold_<chain>_traces_vw
```

## Step 7: Check for Direct Gold Consumers

Verify no models read directly from Gold per-chain tables using `updated_at` for incremental filtering:

```bash
grep -r "ref.*gold_<chain>" nextgen_dbt/models/ --include="*.sql" | grep -v "_vw" | grep -v "test"
```

The only expected consumers are the unified `fact_evm_*` models (via the UNION ALL macro). If any other model references Gold directly, flag it — the `updated_at` semantics change could break it.

**Pass criteria:** No direct consumers outside the UNION ALL macro

## Step 8: Generate Validation Report

Write results to `nextgen_dbt/documentation/gold_view_migration/validation_reports/<chain>_validation.md`:

```markdown
# Gold View Migration Validation: <CHAIN>

**Date:** <YYYY-MM-DD>
**Validator:** Claude Code
**Status:** PASS / FAIL / PARTIAL (with notes)

## Models Validated

| Fact Type | Gold Table | VW View | Parent Table | Parent DB |
|-----------|-----------|---------|-------------|-----------|
| ... | ... | ... | ... | ... |

## Clustering Convergence

| Parent Table | average_depth | average_overlaps | constant_partition_pct | Status |
|-------------|---------------|------------------|----------------------|--------|
| ... | ... | ... | ... | PASS/FAIL |

## Row Count Parity

| Fact Type | Gold Table | VW View | Match | Notes |
|-----------|-----------|---------|-------|-------|
| ... | ... | ... | YES/NO | ... |

## Data Parity (block_date = <sample_date>)

| Fact Type | Gold Count | VW Count | Hash Match | Gold-Only | VW-Only |
|-----------|-----------|----------|------------|-----------|---------|
| ... | ... | ... | YES/NO | ... | ... |

## Query Performance

| Test | Gold (GB / sec) | VW (GB / sec) | Ratio | Status |
|------|----------------|---------------|-------|--------|
| events recent 3-day | ... | ... | ... | PASS/FAIL |
| events historical 3-day | ... | ... | ... | PASS/FAIL |

## Direct Consumer Check

- [ ] No models outside UNION ALL reference Gold per-chain tables directly

## Conclusion

<Overall assessment and any blockers for cutover>
```

## Interpreting Results

| Result | Action |
|--------|--------|
| All checks PASS | Safe to proceed with `/cutover-gold-views <chain>` |
| Clustering FAIL, others PASS | Wait for clustering to converge, re-run Step 2 only |
| Row count mismatch (VW > Gold) | Gold incremental lag — not blocking, note the delta |
| Row count mismatch (Gold > VW) | Data loss — **blocking**. Investigate parent table completeness |
| Historical performance >5x | Clustering not converged — wait and re-test |
| Direct consumers found | **Blocking** — audit each consumer for `updated_at` dependency |

## Common Issues

| Issue | Cause | Fix |
|-------|-------|-----|
| VW view doesn't exist in Snowflake | VW models not deployed yet | Run `dbt run -s gold_<chain>_*_vw` first |
| Clustering depth very high (>100) | ALTER TABLE not run or just registered | Run ALTER TABLE from `gold_view_migration/clustering/<chain>_clusters.sql`, wait 1-4 hours |
| Row count off by small amount | Incremental timing — Gold caught rows VW's parent hasn't | Re-check after next incremental run |
| `updated_at` columns differ | Expected — Gold stores write time, VW evaluates at query time | Not a failure. Unified table overwrites this column. |
| `ingested_at` columns differ | Expected — Gold stores its write time, VW passes through parent's | Not a failure. Compare `source_row_hash` for data correctness. |
