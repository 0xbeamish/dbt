---
name: size-chain-warehouses
description: Use when a chain needs warehouse sizing — analyzes source row counts, compares against heuristics, recommends Snowflake warehouse sizes for models and tests, optionally applies changes.
---

# Size Chain Warehouses

Analyze source row counts, compare against production heuristics, recommend warehouse sizes for both **models and tests**, and optionally apply changes + create a PR. Covers all nextgen EVM chain fact types (blocks, events, transactions, traces).

**Accepts optional Dagster/dbt build log** — when provided, parses test durations to identify bottlenecks precisely. Without a log, uses row count heuristics.

**Two modes:**
1. **Code changes (default):** Queries row counts, reads current configs, recommends sizes, applies code changes, creates PR
2. **Doc update (re-invoke after Dagster success):** Detects no code changes needed, offers to update `CHAIN_FACT_TABLE_DIRECTORY.md` with fresh row counts

---

## Step 1: Validate Chain & Discover Provider

Accept chain name as argument: `/size-chain-warehouses <chain>`

### Step 1.1: Verify Chain Exists

```bash
ls nextgen_dbt/models/chains/evm/<chain>/
```

If directory does not exist, STOP with error: "Chain `<chain>` not found under `nextgen_dbt/models/chains/evm/`."

### Step 1.2: Determine Provider

Exactly one of these subdirectories should exist:
- `flipside/`
- `goldsky/`
- `dune/`

```bash
ls nextgen_dbt/models/chains/evm/<chain>/
```

Record the provider for subsequent steps.

### Step 1.3: Discover Fact Types

List Gold model files to determine which fact types are onboarded:

```bash
ls nextgen_dbt/models/chains/evm/<chain>/<provider>/gold/gold_<chain>_*.sql
```

Map filenames to fact types:
- `gold_<chain>_blocks.sql` -> `blocks`
- `gold_<chain>_events.sql` -> `events`
- `gold_<chain>_transactions.sql` -> `transactions`
- `gold_<chain>_traces.sql` -> `traces`

Record the list. Some chains may be missing fact types (e.g., Soneium has no blocks/traces, Plume has no traces). Handle gracefully — only analyze fact types that exist.

---

## Step 2: Parse Source Table FQNs

### Step 2.1: Read Source YAML

Read the sources file:

```bash
cat nextgen_dbt/models/chains/evm/<chain>/<provider>/raw/<chain>_sources.yml
```

### Step 2.2: Extract FQNs

From the YAML, extract `database`, `schema`, and each table `name`. Construct fully-qualified names:

**Flipside pattern:**
```
<CHAIN>_FLIPSIDE.CORE.<TABLE_NAME>
```
Table name mapping:
- blocks -> `FACT_BLOCKS`
- events -> `FACT_EVENT_LOGS`
- transactions -> `FACT_TRANSACTIONS`
- traces -> `FACT_TRACES`

**Goldsky pattern:**
```
LANDING_DATABASE.PROD_LANDING.<TABLE_NAME>
```
Table name mapping (from sources.yml):
- blocks -> `RAW_<CHAIN>_BLOCKS_PARQUET`
- events -> `RAW_<CHAIN>_LOGS_PARQUET`
- transactions -> `RAW_<CHAIN>_TRANSACTIONS_PARQUET`
- traces -> `RAW_<CHAIN>_TRACES_PARQUET`

**Dune pattern:**
```
ZKSYNC_DUNE.<CHAIN>.<TABLE_NAME>
```
Table name mapping:
- blocks -> `BLOCKS`
- events -> `LOGS`
- transactions -> `TRANSACTIONS`
- traces -> `TRACES`

### Step 2.3: Map Source Tables to Fact Types

Create a mapping:

```
blocks      -> <FQN>
events      -> <FQN>
transactions -> <FQN>
traces      -> <FQN>
```

Only include fact types discovered in Step 1.3.

---

## Step 3: Query Source Row Counts

### Step 3.1: Choose Query Strategy

**Flipside and Goldsky** — use INFORMATION_SCHEMA (fast, metadata-only, no compute cost):

```sql
SELECT table_catalog || '.' || table_schema || '.' || table_name as fqn,
       row_count
FROM <DATABASE>.INFORMATION_SCHEMA.TABLES
WHERE table_schema = '<SCHEMA>'
  AND table_name IN ('<TABLE_1>', '<TABLE_2>', ...)
ORDER BY row_count DESC;
```

For Flipside: `<DATABASE>` = `<CHAIN>_FLIPSIDE`, `<SCHEMA>` = `CORE`
For Goldsky: `<DATABASE>` = `LANDING_DATABASE`, `<SCHEMA>` = `PROD_LANDING`

**Dune** — views have no metadata row counts, must use COUNT(*):

```sql
SELECT '<FQN>' as fqn, COUNT(*) as row_count FROM <FQN>;
```

Run one query per table. These may take a minute each.

### Step 3.2: Execute Queries

Run via `snowsql`:

```bash
snowsql -c artemis -q "<QUERY>" -o output_format=tsv -o header=false -o friendly=false
```

### Step 3.3: Record Results

Build a table:

| Fact Type | Source FQN | Source Rows |
|-----------|-----------|-------------|
| blocks | ... | ... |
| events | ... | ... |
| transactions | ... | ... |
| traces | ... | ... |

Format row counts in human-readable form (e.g., 78.9B, 6.6B, 83.7M).

---

## Step 4: Read Current Warehouse Configs

### Step 4.1: Read Model Files

For each fact type, read all 3 layer files (or 2 if Silver is deprecated):

- **RAW:** `nextgen_dbt/models/chains/evm/<chain>/<provider>/raw/raw_<chain>_<fact_type>.sql`
- **Bronze:** `nextgen_dbt/models/chains/evm/<chain>/<provider>/bronze/bronze_<chain>_<fact_type>.sql`
- **Gold:** `nextgen_dbt/models/chains/evm/<chain>/<provider>/gold/gold_<chain>_<fact_type>.sql`

Also check Silver if it exists and is enabled:
- **Silver:** `nextgen_dbt/models/chains/evm/<chain>/<provider>/silver/silver_<chain>_<fact_type>.sql`

### Step 4.2: Extract Config Values

From each model file's `{{ config(...) }}` block, extract:

1. **`snowflake_warehouse`** — the warehouse name string (e.g., `'NEXTGEN_POLYGON_LARGE'`)
2. **`pre_hook` / `dynamic_warehouse_prehook` args** — the two arguments: `(small_warehouse, large_warehouse)`
3. **`cluster_by`** — present or absent at Gold layer

### Step 4.3: Check Alignment

**Critical check:** The `snowflake_warehouse` value should match the first argument of `dynamic_warehouse_prehook`. If they don't match, flag as a misalignment issue.

Example of correct alignment:
```sql
snowflake_warehouse='NEXTGEN_POLYGON_LARGE',
pre_hook=[dynamic_warehouse_prehook('NEXTGEN_POLYGON_LARGE', 'NEXTGEN_POLYGON_3XL')],
```

Example of misalignment (flag this):
```sql
snowflake_warehouse='NEXTGEN_POLYGON_SMALL',
pre_hook=[dynamic_warehouse_prehook('NEXTGEN_POLYGON_LARGE', 'NEXTGEN_POLYGON_3XL')],
```

### Step 4.4: Build Config Table

| Fact Type | Layer | snowflake_warehouse | Prehook (incr) | Prehook (burst) | cluster_by |
|-----------|-------|--------------------:|----------------|-----------------|------------|
| traces | RAW | NEXTGEN_POLYGON_LARGE | LARGE | 3XL | - |
| traces | Bronze | NEXTGEN_POLYGON_LARGE | LARGE | 3XL | - |
| traces | Gold | NEXTGEN_POLYGON_LARGE | LARGE | 3XL | block_date |
| events | RAW | NEXTGEN_POLYGON_MEDIUM | MEDIUM | 2XL | - |
| ... | ... | ... | ... | ... | ... |

Note: All layers (RAW, Bronze, Gold) for a given fact type should share the same warehouse sizing. If they don't, flag the inconsistency.

---

## Step 4.5: Check Deployment Readiness

### Step 4.5.1: Check `+enabled` Status

Read the chain's entry in `nextgen_dbt/dbt_project.yml` and check whether `+enabled` is `true` or `false`:

```bash
grep -A 2 "^        <chain>:" nextgen_dbt/dbt_project.yml
```

Record the status. If `+enabled: false`, the chain's models will not be parsed by dbt and will not appear as assets in Dagster — regardless of warehouse sizing.

### Step 4.5.2: Check `+group` Assignment

Verify that `+group: <chain>` is set in `dbt_project.yml` under the chain's directory config. Dagster selects chain models via `AssetSelection.groups("<chain>")`, so a missing group means the Dagster job cannot schedule the chain.

### Step 4.5.3: Check Dagster Job Existence

**NOTE:** Dagster jobs live in an external repository adjacent to `~/dbt/`:

```
~/gokustats-back-end/artemis_dagster/jobs/nextgen_transform_jobs/chain_jobs.py
```

Check whether a job and schedule exist for this chain:

```bash
grep -A 8 "<chain>" ~/gokustats-back-end/artemis_dagster/jobs/nextgen_transform_jobs/chain_jobs.py
```

Verify both exist:
- `daily_nextgen_<chain>_job` — using `AssetSelection.groups("<chain>")`
- `daily_nextgen_<chain>_schedule` — with a cron schedule and `get_default_schedule_status()`

If no Dagster job/schedule exists, flag as a **deployment blocker** — the chain will never run even if enabled and warehouse-sized.

### Step 4.5.4: Report Deployment Status

Include in the summary report:

| Check | Status |
|-------|--------|
| `+enabled` in dbt_project.yml | true / **false** |
| `+group` in dbt_project.yml | `<chain>` / **MISSING** |
| Dagster job in chain_jobs.py | Found / **MISSING** |
| Dagster schedule in chain_jobs.py | Found / **MISSING** |

---

## Step 5: Analyze Snowflake Query Performance & Spillage

### Step 5.1: Query Recent Full-Refresh Performance

For each warehouse used by the chain, query Snowflake's `account_usage.query_history` to check for spillage and performance issues on recent CTAS (full-refresh) runs:

```sql
SELECT
    query_id,
    SUBSTR(query_text, 1, 120) as query_preview,
    warehouse_name,
    warehouse_size,
    ROUND(total_elapsed_time / 1000, 0) as elapsed_seconds,
    ROUND(bytes_scanned / 1e12, 2) as tb_scanned,
    ROUND(bytes_spilled_to_local_storage / 1e12, 2) as tb_spilled_local,
    ROUND(bytes_spilled_to_remote_storage / 1e12, 2) as tb_spilled_remote,
    partitions_scanned,
    partitions_total,
    execution_status
FROM snowflake.account_usage.query_history
WHERE warehouse_name LIKE 'NEXTGEN_<CHAIN>_%'
  AND query_type = 'CREATE_TABLE_AS_SELECT'
  AND start_time >= DATEADD('day', -7, CURRENT_TIMESTAMP())
ORDER BY start_time DESC
LIMIT 20;
```

Execute via snowsql:

```bash
snowsql -c artemis -q "<QUERY>" -o output_format=tsv -o header=true -o friendly=false
```

If no recent CTAS queries exist (chain hasn't had a full-refresh recently), note this and move on.

### Step 5.2: Identify Spillage Issues

**Spillage is the #1 indicator of warehouse sizing problems.** Analyze the results:

| Spillage Level | tb_spilled_local + tb_spilled_remote | Assessment |
|----------------|--------------------------------------|------------|
| None | 0 | Healthy — warehouse is adequately sized |
| Minor | < 1x data scanned | Acceptable — query completes but slower than optimal |
| Significant | 1-5x data scanned | Warning — consider upsizing or removing ORDER BY |
| Severe | > 5x data scanned | Critical — query likely fails or takes hours |

**Key pattern: Spillage from `cluster_by`**

When a Gold model has `cluster_by=["block_date"]`, dbt wraps the CTAS in `ORDER BY (block_date)`. For tables >50B rows, this global sort can cause spillage orders of magnitude larger than the data itself.

**Diagnostic: Compare layers for the same fact type.** If RAW and Bronze show zero spillage on the same warehouse but Gold shows massive spillage, the culprit is almost certainly `cluster_by`.

### Step 5.3: Build Spillage Report

| Model | Warehouse | Size | Elapsed | TB Scanned | TB Spilled (Local) | TB Spilled (Remote) | Status |
|-------|-----------|------|---------|-----------|-------------------|---------------------|--------|
| gold_<chain>_traces | NEXTGEN_<CHAIN>_3XL | 3X-Large | 13291s | 16.4 | 148.5 | 90.5 | FAIL |
| bronze_<chain>_traces | NEXTGEN_<CHAIN>_3XL | 3X-Large | 4685s | 16.0 | 0 | 0 | SUCCESS |
| raw_<chain>_traces | NEXTGEN_<CHAIN>_3XL | 3X-Large | 3588s | 16.3 | 0 | 0 | SUCCESS |

**Flag any queries where:**
- `execution_status` = `FAIL`
- `tb_spilled_local + tb_spilled_remote` > `tb_scanned`
- Gold layer has spillage but RAW/Bronze don't (implies `cluster_by` is the cause)

### Step 5.4: Spillage-Driven Recommendations

If spillage is detected:

1. **Gold-only spillage with `cluster_by`**: Recommend removing `cluster_by` from Gold config. Reference: Base traces (134B rows) — removing `cluster_by` eliminated 239 TB spillage and reduced runtime from 3.7h (FAIL) to ~78min (SUCCESS).

2. **Spillage across all layers**: The warehouse is genuinely undersized for the data volume. Recommend upsizing the burst warehouse.

3. **No spillage, but slow**: Query fits in memory but is compute-bound. Current sizing is adequate; no change needed.

**IMPORTANT:** Upsizing the warehouse does NOT fix `cluster_by` spillage. Even a 4XL (512 GB memory) cannot sort 16+ TB in memory. The fix is removing the ORDER BY (via removing `cluster_by`), not adding more memory.

---

## Step 5.5: Analyze Test Warehouse Sizing

### Background

**Tests scan the full materialized table regardless of incremental vs full-refresh.** dbt tests are separate nodes — they don't inherit the model's `pre_hook` (which switches to the burst warehouse). Tests run on the model's `snowflake_warehouse` config value (the incremental warehouse), which is often undersized for scanning billions of rows.

On a 13B row table, a uniqueness test (`GROUP BY` + `HAVING COUNT(*) > 1`) on MEDIUM took 5.3 hours. On 2XL it would take ~20 minutes.

### Step 5.5.1: Parse Dagster Log (if provided)

If the user provided a Dagster/dbt build log (via `--log` argument or pasted), parse it to extract test durations:

**Pattern to extract:**
```
N of M PASS <test_name> ... [PASS in <duration>s]
N of M FAIL <test_name> ... [FAIL <count> in <duration>s]
```

Build a table of test durations sorted by elapsed time descending:

| Test | Model | Duration | Status |
|------|-------|----------|--------|
| unique_combination_of_columns_raw_<chain>_transactions | RAW transactions | 19141s (5.3h) | PASS |
| unique_combination_of_columns_raw_<chain>_token_transfers | RAW token_transfers | 7010s (1.9h) | PASS |
| equal_rowcount_bronze_<chain>_token_transfers | Bronze token_transfers | 2385s (40m) | PASS |
| ... | ... | ... | ... |

**Flag any test taking >10 minutes** as a candidate for a warehouse override.

### Step 5.5.2: Query Test Performance from Snowflake (if no log)

If no Dagster log is available, query Snowflake for recent test queries:

```sql
SELECT
    query_id,
    SUBSTR(query_text, 1, 200) as query_preview,
    warehouse_name,
    warehouse_size,
    ROUND(total_elapsed_time / 1000, 0) as elapsed_seconds,
    ROUND(bytes_scanned / 1e9, 1) as gb_scanned,
    execution_status
FROM snowflake.account_usage.query_history
WHERE warehouse_name LIKE 'NEXTGEN_<CHAIN>_%'
  AND query_type = 'SELECT'
  AND (query_text ILIKE '%group by%having%count%'
       OR query_text ILIKE '%count(*)%from%count(*)%')
  AND start_time >= DATEADD('day', -7, CURRENT_TIMESTAMP())
ORDER BY total_elapsed_time DESC
LIMIT 20;
```

### Step 5.5.3: Read Current Test Warehouse Configs

Check all schema.yml files for existing test warehouse overrides:

```bash
grep -A2 "snowflake_warehouse" nextgen_dbt/models/chains/evm/<chain>/<provider>/*/schema.yml
```

Most tests will have NO override (they inherit the model's `snowflake_warehouse`). Record which tests already have overrides and which don't.

### Step 5.5.4: Apply Test Warehouse Heuristics

Based on the **table row count that the test scans** (not the source row count — the materialized target table), recommend test warehouse overrides:

| Table Rows | Test Warehouse Override | Rationale |
|-----------|------------------------|-----------|
| <500M | None (use model default) | Tests complete in <2 min on MEDIUM |
| 500M-5B | XL | Uniqueness/rowcount tests need more compute |
| 5B-20B | 2XL | Large scan; MEDIUM would take hours |
| 20B+ | 3XL | Extreme scale; prevent test timeouts |

**Which tests get overrides:**
- `dbt_utils.unique_combination_of_columns` — scans full table with GROUP BY (most expensive)
- `dbt_utils.equal_rowcount` — two COUNT(*) queries across full tables
- `unique` (column-level) — scans full table

**Which tests DON'T need overrides:**
- `not_null` — single column scan, fast even on MEDIUM
- `timestamp_range_match` — MIN/MAX aggregation, fast
- `accepted_values` — typically on small dimension tables

### Step 5.5.5: Build Test Sizing Report

| Test | Model | Table Rows | Current WH | Recommended WH | Override Needed? |
|------|-------|-----------|-----------|---------------|-----------------|
| unique_combination (transaction_hash) | RAW transactions | 13B | MEDIUM | 2XL | **YES** |
| equal_rowcount (vs RAW) | Bronze transactions | 13B | MEDIUM | 2XL | **YES** |
| unique_combination (tx_hash, log_index, ...) | RAW token_transfers | 4.8B | MEDIUM | XL | **YES** |
| equal_rowcount (vs RAW) | Bronze token_transfers | 4.8B | MEDIUM | XL | **YES** |
| not_null (block_number) | RAW blocks | 80M | MEDIUM | MEDIUM | No |

### Step 5.5.6: Apply Test Warehouse Overrides

For each test that needs an override, edit the schema.yml to add `config: snowflake_warehouse:`:

```yaml
tests:
  - dbt_utils.unique_combination_of_columns:
      combination_of_columns:
        - transaction_hash
      config:
        snowflake_warehouse: NEXTGEN_<CHAIN>_2XL
```

**Important:** The override warehouse must exist (verified in Step 8). Test warehouse overrides share the same pool as model warehouses — no additional warehouses need to be created.

Include test warehouse changes in the same PR as model warehouse changes (Step 11).

### Step 5.5.7: Verify No `cluster_by` on Silver

While analyzing tests, also check that `cluster_by` only appears at the Gold layer:

```bash
grep "cluster_by" nextgen_dbt/models/chains/evm/<chain>/<provider>/*/silver_*.sql
grep "cluster_by" nextgen_dbt/models/chains/evm/<chain>/<provider>/*/raw_*.sql
grep "cluster_by" nextgen_dbt/models/chains/evm/<chain>/<provider>/*/bronze_*.sql
```

Any `cluster_by` on RAW, Bronze, or Silver is incorrect and should be flagged for removal.

---

## Step 6: Read Directory Document

### Step 6.1: Read Current Directory

Read `nextgen_dbt/documentation/overview/CHAIN_FACT_TABLE_DIRECTORY.md`.

### Step 6.2: Extract Chain Entries

For the target chain, extract the existing directory entries:
- Source rows (documented)
- WH (incr) and WH (burst)
- Cluster status
- Status (Active/Disabled)

### Step 6.3: Detect Staleness

Compare documented row counts (from directory) against queried row counts (from Step 3):

| Fact Type | Documented | Queried | Delta |
|-----------|-----------|---------|-------|
| traces | 78.9B | 82.1B | +4.1% |
| events | 39.0B | 41.2B | +5.6% |

Flag entries where the delta is significant (>10%).

---

## Step 7: Compute Recommendations

### Step 7.1: Apply Sizing Heuristics

Based on **source row count**, recommend incremental and burst warehouse sizes:

| Source Rows | Recommended Incr | Recommended Burst | Rationale |
|-------------|-----------------|-------------------|-----------|
| <10B | SMALL | XL | Default tier; daily volume is manageable |
| 10-25B | MEDIUM | 2XL | Growing tables; incremental still moderate |
| 25-50B | MEDIUM | 2XL | Large tables but daily delta still fits MEDIUM |
| 50-80B | LARGE | 3XL | Massive tables; LARGE needed for daily merge overhead |
| 80B+ | MEDIUM | 3XL | At extreme scale, MEDIUM handles daily volume; 3XL for full-refresh only |

**Notes:**
- 80B+ uses MEDIUM (not LARGE) for incremental because daily volume is manageable — it's the full-refresh that needs 3XL
- BSC traces (113.6B) uses MEDIUM/3XL following this pattern
- All layers (RAW, Bronze, Gold) share the same sizing for a given fact type
- Silver (if active) also shares the same sizing

### Step 7.2: Cluster-by Recommendation

- **Default:** `cluster_by=["block_date"]` at Gold layer for tables <50B rows
- **Remove `cluster_by`** for Gold models >50B rows where Step 5 detected spillage on full-refresh
- **Exception chains (no `cluster_by`):** BSC traces (113.6B), Arbitrum traces (38.8B), Base traces (134B) — all had `cluster_by` removed due to catastrophic spillage on full-refresh
- **If Step 5 shows Gold-only spillage:** Recommend removing `cluster_by` regardless of row count — spillage proves the ORDER BY is too expensive
- **If no Step 5 data available** (no recent full-refresh): Use the 50B threshold as a conservative guide and flag for monitoring on next full-refresh

### Step 7.3: Cross-Reference Precedent

Reference similar-sized chains already in the directory doc for validation:

```
Example: If recommending MEDIUM/2XL for 39B events, cite:
  - polygon events: 39.0B -> MEDIUM/2XL (active, confirmed working)
  - bsc events: 44.5B -> MEDIUM/2XL (active, confirmed working)
```

### Step 7.4: Build Recommendation Table

| Fact Type | Source Rows | Current Incr | Current Burst | Rec. Incr | Rec. Burst | Change? |
|-----------|-------------|-------------|--------------|-----------|-----------|---------|
| traces | 78.9B | LARGE | 3XL | LARGE | 3XL | No |
| events | 39.0B | MEDIUM | 2XL | MEDIUM | 2XL | No |
| transactions | 6.6B | SMALL | XL | SMALL | XL | No |
| blocks | 83.7M | SMALL | XL | SMALL | XL | No |

---

## Step 8: Check Warehouse Existence

### Step 8.1: Query Existing Warehouses

```sql
SHOW WAREHOUSES LIKE 'NEXTGEN_<CHAIN>_%';
```

Execute via snowsql:

```bash
snowsql -c artemis -q "SHOW WAREHOUSES LIKE 'NEXTGEN_<CHAIN>_%';" -o output_format=tsv -o header=false -o friendly=false
```

### Step 8.2: Verify All Needed Warehouses Exist

For each unique warehouse size in the recommendation, verify the warehouse exists:

```
NEXTGEN_<CHAIN>_SMALL
NEXTGEN_<CHAIN>_MEDIUM   (if any fact type needs it)
NEXTGEN_<CHAIN>_LARGE    (if any fact type needs it)
NEXTGEN_<CHAIN>_XL
NEXTGEN_<CHAIN>_2XL      (if any fact type needs it)
NEXTGEN_<CHAIN>_3XL      (if any fact type needs it)
```

### Step 8.3: Flag Missing Warehouses

**Missing warehouses are BLOCKERS.** Models will fail at runtime with `USE WAREHOUSE` errors.

If any recommended warehouse does not exist, STOP and provide the user with CREATE WAREHOUSE SQL to run manually:

```sql
-- Example: Create missing MEDIUM warehouse
CREATE WAREHOUSE NEXTGEN_<CHAIN>_MEDIUM
  WITH WAREHOUSE_SIZE = 'MEDIUM'
  AUTO_SUSPEND = 60
  AUTO_RESUME = TRUE
  INITIALLY_SUSPENDED = TRUE;
```

**CRITICAL:** Per CLAUDE.md rules, NEVER execute CREATE WAREHOUSE yourself. Only provide the SQL for the user to run.

**CHECKPOINT:** Wait for user confirmation that missing warehouses are created before proceeding to code changes.

---

## Step 9: Compare Test Coverage

### Step 9.1: Identify Reference Chain

Based on provider, select the reference chain for test comparison:

| Provider | Reference Chain | Rationale |
|----------|----------------|-----------|
| Flipside | ethereum | Most complete Flipside implementation |
| Goldsky | ink | Reference Goldsky implementation |
| Dune | kaia | Reference Dune implementation |

### Step 9.2: Read Schema Files

Read schema.yml at Bronze and Gold layers for both the target chain and reference chain:

**Target:**
```
nextgen_dbt/models/chains/evm/<chain>/<provider>/bronze/schema.yml
nextgen_dbt/models/chains/evm/<chain>/<provider>/gold/schema.yml
```

**Reference:**
```
nextgen_dbt/models/chains/evm/<reference>/<provider>/bronze/schema.yml
nextgen_dbt/models/chains/evm/<reference>/<provider>/gold/schema.yml
```

### Step 9.3: Extract Test Definitions

For each model in the schema.yml, extract:
- Model-level tests (e.g., `equal_rowcount`, `compare_to_legacy`)
- Column-level tests (e.g., `unique`, `not_null`)

### Step 9.4: Build Comparison Table

| Layer | Model | Test | Reference Has? | Target Has? | Gap? |
|-------|-------|------|----------------|-------------|------|
| Gold | traces | equal_rowcount vs silver | Yes | No | **MISSING** |
| Gold | traces | unique [transaction_hash, trace_index] | Yes | Yes | OK |
| Gold | events | not_null: block_number | Yes | No | **MISSING** |
| Bronze | blocks | not_null: block_hash | Yes | Yes | OK |
| ... | ... | ... | ... | ... | ... |

Flag all gaps as informational — these are recommendations, not blockers for warehouse sizing.

---

## Step 10: Present Findings & Save Report

### Step 10.1: Summary Report

Generate the report content below, then **both** display it to the user and write it to:

```
nextgen_dbt/documentation/warehouse_sizing_reports/<chain>_warehouse_sizing_report.md
```

If the file already exists, overwrite it with the latest analysis. Create the directory if it doesn't exist.

Present a comprehensive summary:

```markdown
## Warehouse Sizing Analysis: <CHAIN>

**Provider:** <provider>
**Fact Types:** blocks, events, transactions, traces
**Date:** <today>

### Source Row Counts

| Fact Type | Source Table | Row Count |
|-----------|-------------|-----------|
| traces | ... | 78.9B |
| events | ... | 39.0B |
| transactions | ... | 6.6B |
| blocks | ... | 83.7M |

### Current vs Recommended Sizing

| Fact Type | Source Rows | Current (incr/burst) | Recommended (incr/burst) | Change? |
|-----------|-------------|---------------------|-------------------------|---------|
| traces | 78.9B | LARGE/3XL | LARGE/3XL | No |
| events | 39.0B | MEDIUM/2XL | MEDIUM/2XL | No |
| transactions | 6.6B | SMALL/XL | SMALL/XL | No |
| blocks | 83.7M | SMALL/XL | SMALL/XL | No |

### Precedent

| Comparable Chain | Fact Type | Source Rows | Warehouse | Status |
|-----------------|-----------|-------------|-----------|--------|
| bsc | traces | 113.6B | MEDIUM/3XL | Active |
| arbitrum | traces | 38.8B | MEDIUM/2XL | Active |

### Warehouse Existence

| Warehouse | Exists? |
|-----------|---------|
| NEXTGEN_<CHAIN>_SMALL | Yes |
| NEXTGEN_<CHAIN>_LARGE | Yes |
| NEXTGEN_<CHAIN>_XL | Yes |
| NEXTGEN_<CHAIN>_3XL | Yes |

### Spillage Analysis (Full-Refresh Performance)

[If Step 5 returned data, include the spillage report table from Step 5.3]
[If no recent CTAS queries found, note: "No recent full-refresh data available — monitor on next run"]

| Model | Warehouse | Elapsed | TB Scanned | TB Spilled (L+R) | Status | Action |
|-------|-----------|---------|-----------|------------------|--------|--------|
| gold_<chain>_traces | 3XL | 13291s | 16.4 | 239.0 | FAIL | Remove cluster_by |
| bronze_<chain>_traces | 3XL | 4685s | 16.0 | 0 | SUCCESS | None |

[Flag critical findings: cluster_by-induced spillage, failed queries, undersized warehouses]

### Test Warehouse Overrides

[Table from Step 5.5.5 — only show tests that need overrides]

| Test | Model | Table Rows | Current WH | Recommended WH |
|------|-------|-----------|-----------|---------------|
| unique_combination (transaction_hash) | RAW transactions | 13B | MEDIUM | 2XL |
| equal_rowcount (vs RAW) | Bronze transactions | 13B | MEDIUM | 2XL |

[If Dagster log was provided, include observed durations]

### Config Alignment

[Report any misalignments between snowflake_warehouse and prehook first arg]

### Deployment Readiness

| Check | Status |
|-------|--------|
| `+enabled` in dbt_project.yml | true / false |
| `+group` in dbt_project.yml | <chain> / MISSING |
| Dagster job in chain_jobs.py | Found / MISSING |
| Dagster schedule in chain_jobs.py | Found / MISSING |

[If chain is disabled, include activation checklist — see Step 10.2]

### Test Coverage Gaps (vs <reference> reference)

[Table from Step 9.4 — only show gaps]

### Directory Staleness

[Table from Step 6.3 — only show stale entries]
```

### Step 10.2: Decision Point

**If chain is disabled (`+enabled: false`):**
Present an activation checklist:

```
### Activation Checklist for <chain>

1. **Flip enable flag:** Set `+enabled: true` in `nextgen_dbt/dbt_project.yml`
2. **Verify Dagster job exists:** Check `~/gokustats-back-end/artemis_dagster/jobs/nextgen_transform_jobs/chain_jobs.py`
   - Need: `daily_nextgen_<chain>_job` with `AssetSelection.groups("<chain>")`
   - Need: `daily_nextgen_<chain>_schedule` with cron and `get_default_schedule_status()`
3. **Deploy dbt + Dagster** so assets appear in Dagster UI
4. **Trigger manual full-refresh** to bootstrap tables (first run cannot be incremental)
5. **Daily schedule** handles incremental runs after bootstrap
```

Offer to flip the enable flag and create a PR if the user wants.

**If no code changes needed (and chain is enabled):**
- Report "All warehouse sizes are correctly configured."
- Check if directory doc needs updating (stale row counts). If so, offer doc update mode (skip to Step 12).
- If everything is current, report completion and stop.

**If code changes are needed:**
- Present the specific files and changes required
- Ask user for approval before proceeding to Step 11

**If warehouses are missing (from Step 8):**
- Report the blocker
- Provide CREATE WAREHOUSE SQL for user to run
- STOP and wait for user to confirm warehouses are created before proceeding

---

## Step 11: Apply Code Changes (PR #1)

### Step 11.1: Create Branch

```bash
git checkout -b warehouse-sizing/<chain>
```

### Step 11.2: Edit Model Files

For each fact type that needs changes, update ALL layer files (RAW, Bronze, Silver if active, Gold):

**Change `snowflake_warehouse`:**
```
snowflake_warehouse='NEXTGEN_<CHAIN>_<NEW_SIZE>',
```

**Change `dynamic_warehouse_prehook` args:**
```
pre_hook=[dynamic_warehouse_prehook('NEXTGEN_<CHAIN>_<NEW_INCR>', 'NEXTGEN_<CHAIN>_<NEW_BURST>')],
```

Use the Edit tool for each file. Verify both values are updated in lockstep.

### Step 11.2b: Apply Test Warehouse Overrides

For each test identified in Step 5.5.5 as needing an override, edit the corresponding schema.yml:

```yaml
# Add config block to expensive tests
tests:
  - dbt_utils.unique_combination_of_columns:
      combination_of_columns:
        - transaction_hash
      config:
        snowflake_warehouse: NEXTGEN_<CHAIN>_<SIZE>
```

Apply overrides to ALL layers (RAW, Bronze, Silver, Gold) for consistency.

### Step 11.3: Verify Post-Edit Alignment

Re-read each edited file and confirm:
- `snowflake_warehouse` matches prehook first arg
- All layers for the same fact type have identical sizing
- No typos in warehouse names

### Step 11.4: Compile Check

```bash
cd ~/dbt/nextgen_dbt && source syncenv && dbt compile -s <list of changed models>
```

Answer "n" when prompted about dropping dev schema.

### Step 11.5: Commit and Push

```bash
git add <list of changed files>
git commit -m "$(cat <<'EOF'
feat(<chain>): update warehouse sizing for <fact_types>

<Brief summary of changes, e.g.:>
- traces: SMALL/XL -> LARGE/3XL (78.9B source rows)
- events: SMALL/XL -> MEDIUM/2XL (39.0B source rows)

Sizing based on source row counts and production heuristics.
See CHAIN_FACT_TABLE_DIRECTORY.md for full inventory.

Co-Authored-By: Claude Opus 4.6 <noreply@anthropic.com>
EOF
)"

git push -u origin warehouse-sizing/<chain>
```

### Step 11.6: Create PR

```bash
gh pr create --title "feat(<chain>): update warehouse sizing for <fact_types>" --body "$(cat <<'EOF'
## Summary
- Updated warehouse sizing for <chain> based on source row count analysis

## Changes

| Fact Type | Source Rows | Old (incr/burst) | New (incr/burst) |
|-----------|-------------|------------------|-----------------|
| <fact_type> | <rows> | <old> | <new> |

## Sizing Heuristic

| Source Rows | Incremental | Burst (full-refresh) |
|-------------|-------------|---------------------|
| <10B | SMALL | XL |
| 10-25B | MEDIUM | 2XL |
| 25-50B | MEDIUM | 2XL |
| 50-80B | LARGE | 3XL |
| 80B+ | MEDIUM | 3XL |

## Precedent

| Chain | Fact Type | Source Rows | Warehouse |
|-------|-----------|-------------|-----------|
| <comparable chain> | <type> | <rows> | <size> |

## Warehouse Existence
All referenced warehouses verified to exist in Snowflake.

## Post-Merge
After merge, trigger affected models on Dagster. Once confirmed successful, run `/size-chain-warehouses <chain>` again to update the directory doc.

---
Generated with [Claude Code](https://claude.com/claude-code)
EOF
)"
```

Report the PR URL to the user.

---

## Step 12: Doc Update Mode (PR #2)

This step is reached when re-invoking the skill after code changes are already live.

### Step 12.1: Detect Mode

If Step 7 determines that all current warehouse configs already match recommendations:
- No code changes needed
- Check if `CHAIN_FACT_TABLE_DIRECTORY.md` row counts are stale (>10% delta from queried values)
- Or if warehouse sizes in the doc don't match the code

### Step 12.2: Ask User

```
No warehouse code changes needed for <chain> — all sizes match recommendations.

However, the directory doc has stale data:
- <fact_type>: documented as X, actual is Y

Would you like to update CHAIN_FACT_TABLE_DIRECTORY.md? This creates a separate doc-only PR.
```

### Step 12.3: Update Directory Doc

Edit `nextgen_dbt/documentation/overview/CHAIN_FACT_TABLE_DIRECTORY.md`:
- Update row counts for this chain's entries
- Update warehouse sizes if they changed
- Update the `Generated:` date in the header
- Sort entries by source row count descending (maintain existing sort order)

Use the Edit tool to make targeted changes to the affected rows.

### Step 12.4: Commit and PR

```bash
git checkout -b docs/update-directory-<chain>
git add nextgen_dbt/documentation/overview/CHAIN_FACT_TABLE_DIRECTORY.md
git commit -m "$(cat <<'EOF'
docs: update CHAIN_FACT_TABLE_DIRECTORY.md for <chain>

Refresh source row counts and warehouse sizes from production.

Co-Authored-By: Claude Opus 4.6 <noreply@anthropic.com>
EOF
)"
git push -u origin docs/update-directory-<chain>

gh pr create --title "docs: update directory for <chain> warehouse sizing" --body "$(cat <<'EOF'
## Summary
- Updated source row counts and warehouse sizes for <chain> in CHAIN_FACT_TABLE_DIRECTORY.md

## Changes

| Fact Type | Old Row Count | New Row Count | Old WH | New WH |
|-----------|--------------|--------------|--------|--------|
| ... | ... | ... | ... | ... |

---
Generated with [Claude Code](https://claude.com/claude-code)
EOF
)"
```

Report the PR URL to the user.

---

## Quick Reference

### Sizing Heuristic Table

| Source Rows | Incr WH | Burst WH | Example Chains |
|-------------|---------|----------|----------------|
| <10B | SMALL | XL | ethereum traces (16.1B), most blocks/txns |
| 10-25B | MEDIUM | 2XL | celo traces (22.8B), ethereum traces (16.1B) |
| 25-50B | MEDIUM | 2XL | polygon events (39.0B), arbitrum traces (38.8B), bsc events (44.5B) |
| 50-80B | LARGE | 3XL | polygon traces (78.9B), optimism traces (51.5B) |
| 80B+ | MEDIUM | 3XL | bsc traces (113.6B) |

### Test Warehouse Heuristic Table

| Table Rows | Test WH Override | Applies To |
|-----------|-----------------|------------|
| <500M | None (model default) | Tests complete in <2 min on MEDIUM |
| 500M-5B | XL | uniqueness, equal_rowcount |
| 5B-20B | 2XL | uniqueness, equal_rowcount |
| 20B+ | 3XL | uniqueness, equal_rowcount |

**Override via schema.yml `config:` block on individual tests.** Only needed for expensive scan tests (uniqueness, equal_rowcount). Lightweight tests (not_null, timestamp_range_match) don't need overrides.

### Reference Chains by Provider

| Provider | Reference Chain |
|----------|----------------|
| Flipside | ethereum |
| Goldsky | ink |
| Dune | kaia |

### Key Files

| File | Purpose |
|------|---------|
| `nextgen_dbt/dbt_project.yml` | `+enabled` and `+group` settings per chain |
| `nextgen_dbt/macros/warehouse/dynamic_warehouse_prehook.sql` | Warehouse switching macro |
| `nextgen_dbt/documentation/overview/CHAIN_FACT_TABLE_DIRECTORY.md` | Full inventory document |
| `nextgen_dbt/models/chains/evm/<chain>/<provider>/raw/<chain>_sources.yml` | Source table definitions |
| `nextgen_dbt/models/chains/evm/<chain>/<provider>/<layer>/<layer>_<chain>_<fact_type>.sql` | Model files with warehouse configs |
| `nextgen_dbt/models/chains/evm/<chain>/<provider>/<layer>/schema.yml` | Test definitions |
| `~/gokustats-back-end/artemis_dagster/jobs/nextgen_transform_jobs/chain_jobs.py` | Dagster job/schedule definitions (external repo) |

### Warehouse Name Pattern

```
NEXTGEN_<CHAIN>_<SIZE>
```

Where `<SIZE>` is one of: `SMALL`, `MEDIUM`, `LARGE`, `XL`, `2XL`, `3XL`

### Known Anomalies

- **Base traces** (134B): Gold has no `cluster_by` — removed after full-refresh caused 239 TB spillage (14.6x data scanned) and FAIL on 3XL. Bronze/RAW handle same data with zero spillage (PR #3236)
- **BSC traces** (113.6B): Gold has no `cluster_by` (intentionally removed for performance)
- **Arbitrum traces** (38.8B): Gold has no `cluster_by` (same pattern as BSC)
- **Soneium**: Missing blocks and traces (only events + transactions)
- **Plume**: Missing blocks at Gold, missing traces entirely
- **Story/Tempo**: No traces
- **Linea**: All fact types disabled
- **Berachain**: All fact types disabled
