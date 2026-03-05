# Partition Clustering & Incremental Predicate Pruning Analysis

**Date:** 2026-03-05
**Trigger:** Worldchain traces incremental MERGE timeout (6h) on MEDIUM warehouse
**Status:** Open — requires architectural decision

---

## Executive Summary

Incremental predicates across all nextgen chain models are **syntactically correct but operationally useless**. Snowflake's `SYSTEM$CLUSTERING_INFORMATION` reveals that every chain table examined has **maximum partition overlap** — meaning every micro-partition contains data spanning the full history. Predicates like `block_timestamp >= dateadd(day, -4, ...)` cannot prune any partitions because every partition potentially contains matching rows.

This is not a bug in the predicate logic. It's a consequence of how Goldsky/Flipside data is loaded during full-refresh (CTAS), combined with the fact that no chain table has automatic clustering enabled at the RAW or Bronze layers.

**Impact:** Incremental MERGEs scan 35-99% of all partitions for what should be a 3-day window. For small tables this is tolerable; for 31B+ row tables (Worldchain traces), it causes 6-hour timeouts.

---

## Evidence

### Worldchain Clustering Depth (2026-03-05)

Queried via `SYSTEM$CLUSTERING_INFORMATION('<table>', '(<column>')`:

| Table | Column | Total Partitions | Avg Depth | Avg Overlaps | Assessment |
|-------|--------|-----------------|-----------|--------------|------------|
| RAW.WORLDCHAIN.FACT_TRACES | block_timestamp | 629,310 | **629,310** | 629,309 | Maximum overlap — zero pruning possible |
| BRONZE.WORLDCHAIN.FACT_TRACES | block_date | 187,701 | **187,701** | 187,700 | Maximum overlap — zero pruning possible |

**Interpretation:** `average_depth = total_partition_count` means every partition overlaps with every other partition. All partitions land in the maximum depth histogram bucket. Snowflake cannot eliminate any partitions based on the predicate column.

### Worldchain MERGE Partition Scan Ratios (Last 7 Days)

From `snowflake.account_usage.query_history`:

| Model | Warehouse | Partitions Scanned / Total | % Scanned | TB Scanned | Elapsed | Status |
|-------|-----------|---------------------------|-----------|-----------|---------|--------|
| RAW traces MERGE | MEDIUM | 630,597 / 1,514,472 | **41.6%** | 9.24 | 21,589s | **FAIL** |
| RAW traces MERGE | MEDIUM | 630,847 / 1,514,347 | **41.7%** | 7.16 | 16,891s | **FAIL** |
| RAW events MERGE | SMALL | 59,501 / 152,680 | **39.0%** | 1.38 | 6,934s | SUCCESS |
| RAW events MERGE | SMALL | 60,962 / 91,681 | **66.5%** | 1.41 | 8,580s | SUCCESS |
| RAW transactions MERGE | SMALL | 25,847 / 74,183 | **34.8%** | 0.47 | 3,715s | SUCCESS |
| RAW transactions MERGE | SMALL | 26,510 / 47,786 | **55.5%** | 0.48 | 3,890s | SUCCESS |
| Bronze events MERGE | SMALL | 270,585 / 274,156 | **98.7%** | 0.98 | 1,001s | SUCCESS |
| Bronze events MERGE | SMALL | 272,171 / 273,707 | **99.4%** | 1.25 | 1,212s | SUCCESS |
| Gold blocks MERGE | SMALL | 611 / 1,752 | **34.9%** | 0.01 | 3,580s | SUCCESS |

**Key observations:**
- Bronze events scans **99%** of partitions for a 3-day lookback
- RAW traces scans **42%** — but 42% of 1.5M partitions = 630K partitions = 9.24 TB
- Every table has scan ratios far above the theoretical optimum (~1% for 3/270 days)
- Smaller tables survive because scanning 99% of a small table is still fast

### Expected vs Actual Scan Ratios

For a 3-day lookback on a chain active since June 2024 (~270 days):

| Scenario | Expected % Scanned | Actual % Scanned |
|----------|--------------------|------------------|
| Perfect clustering | ~1.1% (3/270 days) | — |
| Moderate clustering | ~5-10% | — |
| **Actual (no clustering)** | — | **35-99%** |

---

## Root Cause

### Why Tables Have Zero Clustering

1. **Full-refresh CTAS loads data in source order, not temporal order.** Goldsky parquet files are organized by filename/ingestion batch, not by block_timestamp. When dbt runs `CREATE TABLE AS SELECT ... FROM source`, the resulting micro-partitions contain rows from arbitrary time ranges.

2. **Incremental MERGEs don't improve partition layout.** MERGE updates rows in-place within existing partitions. New rows are appended to new partitions, but updated rows remain scattered. Over time, the partition structure never self-organizes by date.

3. **No automatic clustering is configured.** dbt's `cluster_by` config only applies at table creation (CTAS). It adds an `ALTER TABLE ... CLUSTER BY` after creation, which enables Snowflake's Automatic Clustering service. Without `cluster_by` in the config, the service is never enabled.

### The `cluster_by` Paradox

Gold models use `cluster_by=["block_date"]` for consumer query performance. But this creates a tension:

- **Gold `cluster_by` is justified** — downstream queries use `WHERE block_date = ...` for analytics
- **Silver `cluster_by` was unjustified** — removed in PR #3257 (Silver is only read by Gold, never queried directly)
- **RAW/Bronze `cluster_by` has never been configured** — these are pipeline-internal tables

The paradox: the tables that most NEED clustering for incremental predicate pruning (RAW/Bronze, which are the largest and have the heaviest MERGEs) are the ones that DON'T have it, because `cluster_by` was historically viewed as a consumer-facing optimization, not a pipeline optimization.

---

## Impact Assessment

### Current State: Which Chains Are At Risk?

Tables become problematic when partition scanning causes timeouts. Based on the Worldchain evidence (31B traces fails at 42% scan on MEDIUM), any table where `row_count * scan_ratio` exceeds the warehouse's compute budget within the Dagster timeout is at risk.

| Chain | Fact Type | Source Rows | Risk |
|-------|-----------|-------------|------|
| BSC | traces | 113.6B | **High** — 42% of 113.6B would be catastrophic |
| Base | traces | 134.0B | **High** — same pattern |
| Polygon | traces | 78.9B | **High** — LARGE warehouse may mask the issue |
| Optimism | traces | 51.5B | **Medium** — similar scale |
| Worldchain | traces | 31.0B | **Confirmed** — MERGE failing on MEDIUM |
| Polygon | events | 39.0B | **Medium** — large enough to be slow |
| BSC | events | 44.5B | **Medium** — same concern |

Note: BSC/Base/Polygon traces may not exhibit this issue if their full-refresh happened to load data in roughly temporal order, or if they've had Automatic Clustering enabled via Gold-layer configs that propagated. This should be verified.

### Diagnosis Commands

To check any table's clustering quality:

```sql
-- Check clustering depth on the predicate column
SELECT SYSTEM$CLUSTERING_INFORMATION('<DATABASE>.<SCHEMA>.FACT_<TYPE>', '(block_timestamp)');
-- or for Bronze/Silver/Gold:
SELECT SYSTEM$CLUSTERING_INFORMATION('<DATABASE>.<SCHEMA>.FACT_<TYPE>', '(block_date)');
```

**Healthy result:** `average_depth` should be < 100, `total_constant_partition_count` > 0
**Unhealthy result:** `average_depth ≈ total_partition_count` (all partitions overlapping)

To check MERGE partition scan efficiency:

```sql
SELECT
    SUBSTR(query_text, 1, 100) as query_preview,
    warehouse_name,
    partitions_scanned,
    partitions_total,
    ROUND(partitions_scanned::float / NULLIF(partitions_total, 0) * 100, 1) as pct_scanned,
    ROUND(bytes_scanned / 1e12, 2) as tb_scanned,
    ROUND(total_elapsed_time / 1000, 0) as elapsed_s,
    execution_status
FROM snowflake.account_usage.query_history
WHERE warehouse_name LIKE 'NEXTGEN_<CHAIN>_%'
  AND query_type = 'MERGE'
  AND start_time >= DATEADD('day', -7, CURRENT_TIMESTAMP())
ORDER BY total_elapsed_time DESC
LIMIT 20;
```

---

## Solution Options

### Option 1: Enable Automatic Clustering on RAW/Bronze (Recommended)

**Approach:** Add `cluster_by` to RAW and Bronze model configs for large tables (>10B rows).

```sql
-- RAW traces config
{{ config(
    ...
    cluster_by=["block_timestamp::date"],
    ...
) }}

-- Bronze traces config
{{ config(
    ...
    cluster_by=["block_date"],
    ...
) }}
```

**How it works:**
- On next full-refresh, dbt issues `ALTER TABLE ... CLUSTER BY (block_timestamp::date)` after CTAS
- Snowflake's Automatic Clustering service begins reorganizing micro-partitions in the background
- Over hours/days, partitions become temporally ordered
- Subsequent incremental MERGEs benefit from efficient partition pruning

**Pros:**
- Self-maintaining after initial setup
- Transparent to all downstream models
- Proven pattern (Gold already uses this)

**Cons:**
- Requires a full-refresh to take effect (which itself is expensive for large tables)
- Ongoing Automatic Clustering credit cost (Snowflake charges for background reclustering)
- The full-refresh CTAS itself won't benefit — improvement comes from background reclustering afterward
- Same spillage concern on full-refresh that prompted removing `cluster_by` from Silver

**Cost/benefit threshold:** Only worth enabling for tables where the incremental MERGE savings outweigh the reclustering cost. Likely justified for tables >10B rows where MERGE scans >30% of partitions.

### Option 2: Manual One-Time Reclustering via ALTER TABLE

**Approach:** Run `ALTER TABLE ... CLUSTER BY (block_date)` on existing tables without a full-refresh.

```sql
-- Run manually (not via dbt)
ALTER TABLE RAW.WORLDCHAIN.FACT_TRACES CLUSTER BY (block_timestamp::date);
ALTER TABLE BRONZE.WORLDCHAIN.FACT_TRACES CLUSTER BY (block_date);
```

**Pros:**
- No full-refresh needed
- Snowflake begins background reclustering immediately
- Can be targeted to specific problem tables

**Cons:**
- Manual DDL (violates CLAUDE.md — must be run by human)
- If dbt model config doesn't also add `cluster_by`, a future full-refresh would create a new table WITHOUT clustering, losing the benefit
- Must pair with Option 1 for durability

**Recommendation:** Use as an immediate fix alongside Option 1 for durability.

### Option 3: Change Incremental Strategy from MERGE to DELETE+INSERT

**Approach:** Replace `incremental_strategy='merge'` with `incremental_strategy='delete+insert'`.

```sql
{{ config(
    ...
    incremental_strategy='delete+insert',
    unique_key=['trace_id'],
    incremental_predicates=[...],
    ...
) }}
```

**How it works:**
- DELETE rows in target matching the predicate window
- INSERT new rows from the source query
- New INSERT creates fresh, temporally-ordered partitions

**Pros:**
- Each incremental run creates well-ordered partitions for the new data
- Over many runs, the table naturally becomes more clustered
- Avoids the complex MERGE join that scales poorly

**Cons:**
- DELETE still scans the full table if unclustered (same partition pruning issue)
- Semantically different from MERGE (doesn't update existing rows, replaces them)
- Potential data loss if the DELETE window doesn't perfectly match the INSERT window
- Not a standard pattern in this codebase

### Option 4: Accept and Upsize Warehouses

**Approach:** Don't fix the clustering; just use bigger warehouses.

**Pros:**
- No schema changes, no full-refreshes, no risk
- Already partially implemented (Worldchain traces → LARGE)

**Cons:**
- Treats the symptom, not the cause
- Costs scale linearly with table growth (LARGE today, XL tomorrow, 2XL next year)
- Doesn't help partition scan efficiency — just throws more compute at the same full scan
- As chains grow, eventually even 3XL won't be enough

---

## Recommended Path Forward

### Phase 1: Immediate (This Week)
- [x] Upsize Worldchain traces to LARGE — unblocks the pipeline (PR #3258)
- [x] Remove Silver `cluster_by` — eliminates wasteful clustering at a pass-through layer (PR #3257)
- [x] Document findings (this document)

### Phase 2: Targeted Fix (Next Sprint)
- [ ] **Audit all chain tables >10B rows** — run `SYSTEM$CLUSTERING_INFORMATION` to identify which tables have degraded clustering
- [ ] **Apply `ALTER TABLE ... CLUSTER BY` manually** to the worst offenders (RAW/Bronze traces for Worldchain, BSC, Base, Polygon, Optimism)
- [ ] **Add `cluster_by` to dbt configs** for the same tables, so future full-refreshes preserve clustering
- [ ] **Monitor** Automatic Clustering costs and MERGE partition scan ratios over 1-2 weeks

### Phase 3: Systematic (Future)
- [ ] **Establish a policy**: all RAW/Bronze tables >10B rows should have `cluster_by` on their date column
- [ ] **Add monitoring**: on-run-end hook or periodic audit that queries `SYSTEM$CLUSTERING_INFORMATION` and alerts when `average_depth > threshold`
- [ ] **Evaluate DELETE+INSERT**: for the largest tables (>50B rows), benchmark DELETE+INSERT vs MERGE to see if the strategy change is more effective than clustering
- [ ] **Consider partition scan ratio test**: a dbt test or post-run check that queries `query_history` and warns when MERGE scans >20% of partitions

---

## Appendix: How Snowflake Partition Pruning Works

### Micro-Partition Metadata

Each Snowflake micro-partition stores min/max metadata for every column. When a query includes `WHERE block_date >= '2026-03-02'`, Snowflake checks each partition's metadata:

- If partition max(block_date) < '2026-03-02' → **pruned** (skipped entirely)
- If partition min(block_date) >= '2026-03-02' → **scanned** (all rows match)
- If partition spans the boundary → **scanned** (some rows match)

### Why Clustering Matters

With good clustering (data sorted by block_date):
```
Partition 1: block_date [2024-06-25, 2024-07-01]  → pruned
Partition 2: block_date [2024-07-01, 2024-07-08]  → pruned
...
Partition N: block_date [2026-03-01, 2026-03-05]  → scanned ✓
```

With no clustering (data randomly distributed):
```
Partition 1: block_date [2024-06-25, 2026-03-05]  → scanned (spans full range!)
Partition 2: block_date [2024-06-25, 2026-03-04]  → scanned (spans full range!)
...
Partition N: block_date [2024-06-26, 2026-03-05]  → scanned (spans full range!)
```

When `average_depth = total_partition_count`, every partition has min/max spanning the full date range, and NO partitions can be pruned.

### `SYSTEM$CLUSTERING_INFORMATION` Reference

| Metric | Healthy | Degraded | Catastrophic |
|--------|---------|----------|--------------|
| `average_depth` | < 10 | 10-1000 | ≈ total_partition_count |
| `average_overlaps` | < 10 | 10-1000 | ≈ total_partition_count |
| `total_constant_partition_count` | > 50% of total | 10-50% | 0 |

---

## References

- [Snowflake: Automatic Clustering](https://docs.snowflake.com/en/user-guide/tables-auto-reclustering)
- [Snowflake: SYSTEM$CLUSTERING_INFORMATION](https://docs.snowflake.com/en/sql-reference/functions/system_clustering_information)
- PR #3257 — Remove `cluster_by` from Silver models
- PR #3258 — Upsize Worldchain traces MEDIUM → LARGE
- `documentation/analyses/future_incremental_enhancement_ideas.md` — Related: late-arriving data detection
- `documentation/overview/CHAIN_FACT_TABLE_DIRECTORY.md` — Source row counts and warehouse sizing inventory
