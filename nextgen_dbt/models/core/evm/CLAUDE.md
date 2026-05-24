# Core EVM Models — Operational Guide

## dbt Execution Order

dbt renders a model file **twice**. Understanding which code runs when is critical — getting this wrong causes silent data corruption.

### Parse phase (execute=False)

dbt renders the full Jinja template to extract config and build the manifest. `{% if execute %}` blocks are skipped. All runtime variables (`detected_event_topics`, `orphan_events`) hold their initialization values (`[]`). Post-hook strings are compiled and stored in the manifest at this point.

**Consequence:** Post-hooks cannot use variables set in execute blocks. They see `[]`, not the runtime values. This is why `cleanup_orphan_token_transfers` uses EXECUTE IMMEDIATE — and reads its inputs (orphan list, pre-update watermark) from session **bridge temp tables** populated in Phase 1b. Same idiom as the detected-events bridge.

### Run phase (execute=True)

dbt renders the template again. This time execute blocks fire `run_query()` calls against Snowflake. The full sequence for `fact_evm_token_transfers`:

```
PHASE 1 — JINJA RENDERING (Snowflake queries via run_query)
│
├─ 1a. Variable initialization
│      Set lookback_days, fully_backfill_*, only_run_chains from vars
│
├─ 1b. Detection block (inside {% if is_incremental() and needs_model_build() %})
│      ├─ GATED by enable_event_detection var (default: false)
│      │  When false: skips all detection queries, logs "Detection DISABLED",
│      │  bridge table created empty (only manual fully_backfill_* flow through)
│      ├─ USE WAREHOUSE (set_detection_warehouse)
│      ├─ Missing chain check (only if only_run_chains set)
│      ├─ Watermark lookup: MIN(synced_through_ts) from metadata_recency
│      ├─ Detection count: NOT EXISTS with tt_output_hash suppression
│      ├─ Topic fetch: get detected (topic_zero, itc) pairs (if count > 0)
│      └─ Orphan detection: artemis_event_ids reclassified away (for logging only)
│
├─ 1c. Detection logging (dbt log output)
│
└─ 1d. Config block renders
       ├─ incremental_predicates: detected topics flow to pred filter
       ├─ post_hook strings: compiled with parse-time values (not 1b values)
       └─ pre_hook: dynamic_warehouse_prehook renders

PHASE 2 — PRE-HOOK
│
└─ 2a. USE WAREHOUSE NEXTGEN_EVM_LARGE (or 2XL for full refresh)

PHASE 3 — MODEL EXECUTION (inside BEGIN/COMMIT transaction)
│
├─ 3a. CREATE TEMP TABLE token_transfers__dbt_tmp AS (SELECT ...)
│      CTE filter widens source: lookback window + detected topics + new chains
│
├─ 3b. DELETE FROM target
│      WHERE (unique_key) IN (staging) AND pred_filter
│      Safe: only deletes rows with replacements in staging
│
├─ 3c. INSERT INTO target FROM staging
│
└─ 3d. COMMIT

PHASE 4 — POST-HOOKS (sequential, outside transaction)
│
├─ 4a. cleanup_orphan_token_transfers (EXECUTE IMMEDIATE)
│      ├─ GATED by enable_event_detection (skipped when false — emits SELECT no-op)
│      ├─ Reads pre-update watermark from `_tt_pre_run_recency` bridge temp
│      │  table (snapshotted in Phase 1b) — order-independent vs update_metadata_recency
│      ├─ DELETE WHERE artemis_event_id IN (reclassified) AND chain IN (...)
│      └─ No-op when subquery returns empty set (<1s)
│
├─ 4b. set_clustering_key
│      ALTER TABLE CLUSTER BY (artemis_chain_id, block_date)
│
└─ 4c. update_metadata_recency (EXECUTE IMMEDIATE)
       ├─ CONDITIONAL: When enable_event_detection=false, only updates epoch chains
       │  (synced_through_ts = '1970-01-01'). Existing chains' watermarks frozen.
       └─ When enable_event_detection=true, updates all chains as before
```

### Warehouse assignment: two mechanisms, two timing windows

| Mechanism | When it runs | How it works | Used by |
|-----------|-------------|--------------|---------|
| `set_detection_warehouse` | Phase 1b (Jinja rendering) | `run_query("USE WAREHOUSE X")` — executes immediately | Detection queries |
| `dynamic_warehouse_prehook` | Phase 2 (pre-hook) | Renders to `USE WAREHOUSE X` string at parse time via `var()` + `flags` | Model execution (CTAS, DELETE, INSERT) |

`dynamic_warehouse_prehook` works as a pre-hook because it only uses parse-time inputs (`var('override_warehouse')`, `var('test_mode')`, `flags.FULL_REFRESH`). No `run_query()` — it's pure Jinja that resolves to a SQL string.

`set_detection_warehouse` exists because detection queries run BEFORE pre-hooks fire. Without it, detection runs on whatever warehouse was last active (often the default SMALL).

### Other key timing implications

- **Post-hooks run AFTER the transaction commits.** If a post-hook fails, the incremental data is already written. The orphan cleanup and watermark update are not transactional with the main model.
- **Post-hook order is no longer load-bearing for orphan cleanup correctness (#4193 fix).** The pre-update watermark is snapshotted into `_tt_pre_run_recency` in Phase 1b and read from there by the cleanup macro. Order-independent vs `update_metadata_recency`. Keep the existing list order anyway — explicit is better than implicit.
- **The CTE new-chain check (`SELECT DISTINCT chain FROM target`) runs during Phase 1** — takes ~35-50s against the 66B-row target. Gated by `needs_model_build()` so it only fires during `dbt run`/`dbt build`, not `dbt compile` or `dbt test`.

## Validation Ethos

**Trace compiled SQL, not dbt logs.** The dbt log tells you what Jinja decided. Snowflake query history tells you what actually executed. Always validate both:

1. **dbt log**: detection counts, orphan counts, chain filters, timing
2. **Snowflake query history**: actual SQL text, rows affected, scan statistics

A correct dbt log with wrong compiled SQL is worse than an error — it's a silent data corruption. The `topic_0 IN (...)` vs `artemis_event_id IN (...)` bug was invisible in dbt logs but deleted 66B rows.

**Test at the grain.** The dim is keyed on `(topic_zero, indexed_topic_count)` → `artemis_event_id`. Any operation that uses `topic_0` alone conflates distinct dim entries. Before writing a DELETE, ask: "does this column uniquely identify what I want to delete?"

**Scope DELETEs to what you're processing.** If `only_run_chains` restricts the incremental to ethereum, the orphan DELETE must also include `AND chain IN ('ethereum')`. An unscoped DELETE on a 66B-row table touches every chain's partitions.

**Verify idempotency.** Run the model twice in succession. The second run should be fast and change nothing meaningful. If it re-triggers expensive operations (orphan DELETEs, backfill scans), something isn't advancing — check watermarks and inequality operators (`>` vs `>=`).

## Validation Workflow

### Running token_transfers

```bash
# Per-chain (scoped detection + orphan cleanup)
dbt run -s fact_evm_token_transfers --target prod --vars '{"only_run_chains": ["ethereum"]}' --threads 1

# Global (all chains, all watermarks advance)
dbt run -s fact_evm_token_transfers --target prod --threads 1
```

### Verifying via Snowflake Query History

After a run, pull the full query chain to validate every step:

```sql
-- Real-time (cross-session, current user, last 10 min)
SELECT query_id, LEFT(query_text, 200) as preview, execution_status,
       total_elapsed_time/1000 as secs, rows_produced, start_time
FROM TABLE(INFORMATION_SCHEMA.QUERY_HISTORY_BY_USER(RESULT_LIMIT => 100))
WHERE start_time >= DATEADD('minutes', -20, CURRENT_TIMESTAMP())
  AND (query_text ILIKE '%token_transfers%'
    OR query_text ILIKE '%NEXTGEN_EVM%'
    OR query_text ILIKE '%metadata_recency%'
    OR query_text ILIKE '%events_metadata%')
ORDER BY start_time ASC;

-- Full query text for a specific query (after ACCOUNT_USAGE catches up, ~45 min)
SELECT query_text, execution_status, total_elapsed_time/1000 as secs, rows_produced
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE query_id = '<query_id>';
```

**Key distinction:** `INFORMATION_SCHEMA.QUERY_HISTORY()` (no args) = current session only. `QUERY_HISTORY_BY_USER()` = all sessions for the current user. dbt runs on a separate connection, so always use the user-scoped variant.

### Expected Query Sequence

A normal incremental run produces this query chain:

| Phase | Query | Expected Time |
|-------|-------|---------------|
| **Detection** | `USE WAREHOUSE NEXTGEN_EVM_LARGE` | <1s |
| | `SELECT COUNT(*) FROM metadata_recency` (missing chain check) | <1s |
| | `SELECT COALESCE(MIN(synced_through_ts)...)` (watermark) | <1s |
| | `SELECT COUNT(*) ... NOT EXISTS ...` (detection count w/ tt_output_hash) | <1s |
| | `SELECT DISTINCT prev.artemis_event_id ...` (orphan detection) | <1s |
| | `CREATE OR REPLACE TEMPORARY TABLE _tt_detected_events ...` (bridge) | <1s |
| | `CREATE OR REPLACE TEMPORARY TABLE _tt_pre_run_recency ...` (recency bridge, #4193) | <1s |
| **CTE Filter** | `SELECT DISTINCT chain FROM token_transfers` (new chain check) | ~35-50s |
| | `SELECT DISTINCT chain, artemis_chain_id FROM decoded_events` | <1s |
| **Pre-hook** | `USE WAREHOUSE NEXTGEN_EVM_LARGE` (dynamic_warehouse_prehook) | <1s |
| **Incremental** | `CREATE TEMP TABLE token_transfers__dbt_tmp` (CTAS staging) | 5-30s |
| | `DELETE FROM ... dbt_internal_dest` (delete+insert DELETE) | 3-15s |
| | `INSERT INTO token_transfers` (delete+insert INSERT) | 3-15s |
| **Post-hooks** | `EXECUTE IMMEDIATE $$ ... $$` (orphan cleanup) | <2s steady state |
| | → watermark lookup (child) | <1s |
| | → DELETE only if orphans found (child) | 0s or varies |
| | `ALTER TABLE ... CLUSTER BY` (set_clustering_key) | <1s |
| | `EXECUTE IMMEDIATE $$ ... $$` (update_metadata_recency) | <2s |

**Steady state total: ~60-120s for 26 chains, ~98M rows.**

### What to Validate in Compiled SQL

**Detection block (queries 1-5):**
- Warehouse should be NEXTGEN_EVM_LARGE (or override_warehouse if set)
- `Detected events: None` in steady state
- `ORPHAN CLEANUP: 0` in steady state (after initial cleanup pass)

**Incremental DELETE:**
- Must have `AND chain IN (...)` when `only_run_chains` is set
- Pred filter must be parenthesized: `AND (block_date >= ... OR ...)` not `AND block_date >= ... OR ...`
- Must include bridge subquery: `OR (topic_0, indexed_topic_count) IN (SELECT ... FROM _de/_tt_detected_events)`
- `rows_produced` should roughly match the INSERT count

**Orphan cleanup DELETE (inside EXECUTE IMMEDIATE):**
- Must use `artemis_event_id IN (...)` NOT `topic_0 IN (...)`
- Must have `AND chain IN (...)` when `only_run_chains` is set
- In steady state: orphan count = 0, DELETE should not appear as a child query
- If DELETE fires with `rows_produced = NULL` (0 rows), investigate — likely a `>=` vs `>` boundary issue

## Parse-Time vs Execute-Time: What Is Available Where

**This is the most important timing concept in this codebase.** Getting it wrong causes silent data corruption (duplicates or missed deletes). Every detection pattern must be designed around this constraint.

> **Related "looks-right-but-isn't" failure mode**: macros emitting boolean expressions for use in `WHERE` clauses must wrap their emit in outer parens, or caller-side `AND` clauses silently bind only to the last `OR` branch per SQL operator precedence. The 2026-05-24 NULL `amount_raw` write-through incident traces to this. See `documentation/metrics/legacy_methodology/extraction_null_contract.md` §3-§5.

### dbt's two rendering passes

dbt renders each model file **twice**:

| Pass | `execute` | `config()` | `is_incremental()` | `run_query()` | Jinja vars |
|------|-----------|------------|---------------------|---------------|------------|
| **Parse** (1st) | `False` | Extracts config into manifest | `False` | Skipped | Only `var()` defaults + `--vars` |
| **Run** (2nd) | `True` | **No-op** (returns `""`) | `True` | Fires against Snowflake | `var()` + execute-block mutations |

**Key consequence:** `incremental_predicates` (the pred filter for DELETE) is locked at parse time. Any Jinja variable mutated during the run pass (Phase 1b detection) is **invisible** to the pred filter.

### What reaches the pred filter vs. what doesn't

| Data source | Available at parse? | In CTE filter? | In pred filter? | Why |
|-------------|--------------------|-----------------|-----------------|----|
| `--vars '{"fully_backfill_chains": [...]}'` (manual) | YES | YES | **YES** | `var()` resolves at parse time → full delete+replace |
| `--vars '{"fully_backfill_events": [...]}'` (manual) | YES | YES (via bridge) | **YES** (via bridge) | Bridge subquery is static SQL string |
| Chains detected in Phase 1b (appended to list) | NO | YES | **NO** | Appended at run time, after config locked |
| Events detected in Phase 1b (via bridge temp table) | NO (as Jinja) | YES (via bridge) | **YES** (via bridge) | Bridge subquery evaluated by Snowflake at DELETE time |

**The `fully_backfill_chains` distinction is subtle but critical:**
- `--vars '{"fully_backfill_chains": ["ethereum"]}'` → parse time → pred filter generates `OR chain IN ('ethereum')` → DELETE matches ALL ethereum rows → full replace. **This is how you backfill an existing chain.**
- Phase 1b detection appends to the same Jinja list at run time → only the CTE filter sees it → DELETE can't match the chain → safe because new chains have zero rows to delete. **This only works for NEW chains.**

### Why chains don't need a bridge but events do

**Chains:** When a new chain is detected, it has **zero existing rows** in the target table. dbt's DELETE is scoped by `WHERE (unique_key) IN (staging)` — if the target has no rows for that chain, the unique_key subquery returns nothing and the DELETE is a no-op. The INSERT adds all new rows unconditionally. The pred filter never needs to match the new chain because there's nothing to delete.

**Events:** When a new event is detected, it has **historical rows across all dates** in the source. These must be inserted into the target. But the target may already have rows for those dates (from other events on the same `(chain, block_date)` partition). Without the event clause in the pred filter, the DELETE would only match the lookback window — historical dates would get duplicates (new rows inserted but old rows not deleted). The bridge table solves this: `OR (topic_0, itc) IN (SELECT ... FROM bridge)` is a static SQL string that Snowflake evaluates at DELETE time, when the temp table exists.

### When to use each pattern

| Scenario | Pattern | Example |
|----------|---------|---------|
| Detected item has **no existing rows** in target | Append to Jinja list, CTE filter only | New chain detection |
| Detected item has **existing rows** that must be replaced | Bridge temp table, both CTE + pred filter | Event backfill |
| Manual override via `--vars` | `var()` — available at parse time everywhere | `fully_backfill_chains`, `fully_backfill_events` |

**Rule of thumb:** If your detection result needs to participate in the DELETE, you need a bridge. If it only needs to participate in the INSERT (because there's nothing to delete), a Jinja list append is sufficient.

**DO NOT** copy the chain detection pattern (Jinja list append) for anything that requires deleting existing rows. It will silently create duplicates because the pred filter won't include the detected items.

## Detection Bridge Pattern

Both `decoded_events` and `token_transfers` use a **session temp table** to bridge execute-time event detection results into parse-time pred filter SQL.

### Why this exists

dbt's `config()` is a no-op at run time (`RuntimeConfigObject.__call__()` returns `""`). The manifest config (including `incremental_predicates`) is locked at parse time, when `detected_event_topics = []`. Without the bridge, the pred filter's event clause is always empty — the DELETE can't surgically reach historical dates for detected events, creating duplicates.

### How it works

```
Phase 1b:  Detection populates Jinja list
           create_detected_events_bridge('_de_detected_events', manual_events, detected_events)
           → CREATE TEMP TABLE with (topic_zero, indexed_topic_count) pairs

Phase 3a:  CTE filter (CTAS staging):
           OR (topic_0, itc) IN (SELECT ... FROM _de_detected_events)

Phase 3b:  Pred filter (DELETE):
           OR (topic_0, itc) IN (SELECT ... FROM _de_detected_events)
```

Both filters reference the same table via SQL subquery. The subquery is a static string in the manifest (parse-safe), evaluated by Snowflake at query time (when the temp table exists).

### Invariants

- Bridge table = `fully_backfill_events` (manual var) + `detected_event_topics` (auto)
- Both CTE and pred filter reference the same bridge table — single source of truth
- Bridge is always created during incremental runs (empty if no events to backfill)
- Bridge is session-scoped — automatically cleaned up when the Snowflake session ends

### Table names

| Model | Bridge table |
|-------|-------------|
| decoded_events | `_de_detected_events` |
| token_transfers | `_tt_detected_events` |

## Architecture: Two Separate DELETEs

A token_transfers run can execute two independent DELETE operations:

### DELETE #1: Incremental delete+insert (dbt-managed)

```sql
DELETE FROM target
WHERE (artemis_chain_id, block_date) IN (SELECT DISTINCT ... FROM staging)
AND <pred_filter>
```

- Scoped by unique_key subquery (only partitions in staging)
- Pred filter adds lookback window + any backfill clauses
- Safe: can only delete rows that have replacements in staging
- Runs INSIDE the dbt transaction (BEGIN/COMMIT)

### DELETE #2: Orphan cleanup (post-hook, outside transaction)

```sql
DELETE FROM target
WHERE artemis_event_id IN (SELECT ... FROM dim WHERE reclassified)
AND chain IN ('ethereum')  -- when only_run_chains is set
```

- Targets specific reclassified artemis_event_ids
- NOT scoped by staging — reaches all history
- Chain-scoped when `only_run_chains` is set (enables partition pruning via cluster key)
- Runs AFTER the dbt transaction completes

### Why artemis_event_id, not topic_0

The dim is keyed on `(topic_zero, indexed_topic_count)` → `artemis_event_id`. A single `topic_zero` like `0xddf252...` (Transfer) has variants:
- `indexed_topic_count=2` → ERC-20 Transfer (token_transfer) — **KEEP**
- `indexed_topic_count=3` → ERC-721 Transfer (other) — **DELETE**

Using `topic_0 IN (...)` deletes ALL variants including legitimate rows. Using `artemis_event_id IN (...)` targets only the specific reclassified variant. This distinction prevented a 66B-row deletion in production.

## Detection System

### Output-hash suppression (inline, not stored)

Both models suppress false-positive detections where only classification columns changed but base table output would be identical.

**token_transfers — tt_output_hash:**
```sql
md5(concat_ws('|', coalesce(event_name, ''), coalesce(event_subtype, '')))
```
Only `event_name` and `event_subtype` affect extraction output. Changes to `event_type` (routing label) or `event_category` (filter) are suppressed.

**decoded_events — de_output_hash:**
```sql
md5(concat_ws('|', coalesce(event_name, ''), coalesce(event_info::varchar, '')))
```
Only `event_name` and `event_info` (ABI definition) affect decode output. Changes to `event_category`, `event_type`, `event_subtype` are view-resolved and suppressed. On 2026-04-04, this suppressed 570/571 classification-only changes that would have caused a 14+ TB full-history scan.

### Orphan detection

Events reclassified FROM `token_transfer` TO another category are detected by comparing previous and current SCD2 versions. Uses strict `>` (not `>=`) on `effective_end_ts` vs the watermark to ensure already-processed reclassifications don't re-trigger on subsequent runs.

This runs in both places:
1. **Compile-time** (in the model's execute block) — for logging only
2. **Post-hook** (in EXECUTE IMMEDIATE) — for the actual DELETE

The compile-time detection CANNOT feed into the post-hook because dbt compiles post_hook strings at parse time (`execute=False`). The post-hook must re-run the query independently via Snowflake scripting.

### Watermark behavior

`synced_through_ts` = `MAX(effective_start_ts) FROM gold_events_metadata WHERE is_current = TRUE`. This tracks the dim's latest entry, not the clock. It only advances when new ABI signatures are added or reclassified in the dim.

Post-hooks execute in order:
1. `cleanup_orphan_token_transfers` — reads watermark from `_tt_pre_run_recency` bridge (#4193); order-independent
2. `set_clustering_key`
3. `update_metadata_recency` — advances watermark to current `MAX(effective_start_ts)`

### Inequality operators matter

| Query | Operator | Why |
|-------|----------|-----|
| Main detection (`effective_start_ts`) | `>` | Watermark IS the max start_ts; `>` excludes already-processed |
| NOT EXISTS prior version (`effective_end_ts`) | `>=` | Need to find the version current at sync time (boundary inclusive) |
| Orphan detection (`effective_end_ts`) | `>` | Must exclude already-cleaned reclassifications at the boundary |

Getting `>=` vs `>` wrong causes either missed detections or repeated 40s DELETE scans that find 0 rows.

## Time Travel Recovery

Token transfers is a **transient table** with **1-day retention**. If a run corrupts data, you have until the same time tomorrow to restore via zero-copy clone.

### Quick restore

```sql
-- 1. Check pre-run row count to confirm the restore point is good
SELECT COUNT(*) FROM GOLD.EVM.TOKEN_TRANSFERS
  AT(TIMESTAMP => '<YYYY-MM-DD HH:MM:SS -TZOFFSET>'::TIMESTAMP_TZ);

-- 2. Rename the damaged table (keeps it around for inspection)
ALTER TABLE GOLD.EVM.TOKEN_TRANSFERS RENAME TO GOLD.EVM.TOKEN_TRANSFERS_DAMAGED;

-- 3. Clone from the restore point (must be TRANSIENT to match)
CREATE TRANSIENT TABLE GOLD.EVM.TOKEN_TRANSFERS
  CLONE GOLD.EVM.TOKEN_TRANSFERS_DAMAGED
  AT(TIMESTAMP => '<YYYY-MM-DD HH:MM:SS -TZOFFSET>'::TIMESTAMP_TZ);

-- 4. Verify
SELECT COUNT(*) FROM GOLD.EVM.TOKEN_TRANSFERS;

-- 5. Clean up once satisfied
DROP TABLE GOLD.EVM.TOKEN_TRANSFERS_DAMAGED;
```

### Key details

- **Transient tables require `CREATE TRANSIENT TABLE ... CLONE`** — `CREATE TABLE ... CLONE` fails with "Transient object cannot be cloned to a permanent object"
- **Zero-copy**: the clone is instant regardless of table size (66B+ rows). No data movement
- **1-day retention**: the clock starts from when the data was written. After retention expires, the historical micro-partitions are purged
- **Timestamp must include timezone**: use `'YYYY-MM-DD HH:MM:SS -0400'::TIMESTAMP_TZ`
- **After restore**: run a normal incremental to backfill the gap between the restore point and now. The 3-day lookback window covers most scenarios

## Materialization Boundary

| Column | On Base Table? | Used For |
|--------|---------------|----------|
| `event_name` | YES | Output column |
| `event_subtype` | INDIRECT | Drives `transfer_category` |
| `event_type` | NO | Extraction CASE routing only |
| `event_category` | NO | WHERE filter only |

Views (`vw_evm_token_transfers_enriched`) re-join to the dim at query time for all classification columns. Dim-only changes (event_type renames, category changes that don't add/remove from the universe) are reflected instantly via views without base table rebuilds.

## Decoded Events Dedup Runbook

Duplicates in `GOLD.EVM.DECODED_EVENTS` are **self-reinforcing**: the `existing_decoded` CTE reads from `{{ this }}` via LEFT JOIN, and duplicate rows fan out through the join, propagating into staging on every incremental run. A GROUP BY guard was added in PR #3622 to prevent new dupes from forming, but existing dupes persist until manually cleaned.

**Background:** Ethereum had 291M duplicate pairs (cleaned 2026-04-06). Other chains may still have dupes — run the audit below per-chain.

### Step 1: Dupe Check (per chain)

```sql
USE WAREHOUSE NEXTGEN_EVM_2XL;

SELECT COUNT(*) as total_dupe_pairs
FROM (
    SELECT transaction_hash, event_index, artemis_chain_id
    FROM GOLD.EVM.DECODED_EVENTS
    WHERE chain = '<chain>'
    GROUP BY 1, 2, 3
    HAVING COUNT(*) > 1
);
```

If 0, the chain is clean. Move to the next chain.

### Step 2: Assess Extent

```sql
WITH dupes AS (
    SELECT block_date, transaction_hash, event_index, artemis_chain_id, COUNT(*) as cnt
    FROM GOLD.EVM.DECODED_EVENTS
    WHERE chain = '<chain>'
    GROUP BY 1, 2, 3, 4
    HAVING COUNT(*) > 1
)
SELECT
    MIN(block_date) as earliest_dupe,
    MAX(block_date) as latest_dupe,
    COUNT(*) as total_dupe_pairs,
    COUNT(DISTINCT block_date) as dates_affected,
    SUM(cnt - 1) as excess_rows
FROM dupes;
```

### Step 3: Dedup (CTAS → DELETE → INSERT)

Use a 2XL+ warehouse. This is a three-step atomic replacement per chain:

```sql
USE WAREHOUSE NEXTGEN_EVM_3XL;

-- 1. Create clean deduped copy
CREATE OR REPLACE TEMPORARY TABLE _chain_decoded_deduped AS
SELECT *
FROM GOLD.EVM.DECODED_EVENTS
WHERE chain = '<chain>'
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY transaction_hash, event_index, artemis_chain_id
    ORDER BY processed_at DESC
) = 1;

-- 2. Delete all chain rows (run immediately — temp table is session-scoped)
DELETE FROM GOLD.EVM.DECODED_EVENTS WHERE chain = '<chain>';

-- 3. Insert clean rows back
INSERT INTO GOLD.EVM.DECODED_EVENTS SELECT * FROM _chain_decoded_deduped;
```

### Step 4: Verify

Re-run the Step 1 dupe check. Expected: 0.

### Step 5: Check Token Transfers Downstream

Dupes cascade downstream. After cleaning decoded_events for a chain, run the same audit on `GOLD.EVM.TOKEN_TRANSFERS`:

```sql
SELECT COUNT(*) as total_dupe_pairs
FROM (
    SELECT transaction_hash, event_index, artemis_chain_id
    FROM GOLD.EVM.TOKEN_TRANSFERS
    WHERE chain = '<chain>'
    GROUP BY 1, 2, 3
    HAVING COUNT(*) > 1
);
```

If dupes found, apply the same CTAS → DELETE → INSERT pattern.

### Notes

- **GROUP BY guard (PR #3622)** prevents new dupes from forming on clean data. The `existing_decoded` CTE now uses `GROUP BY transaction_hash, event_index, artemis_chain_id` instead of a bare SELECT, collapsing any existing dupes before the LEFT JOIN.
- **Ethereum** was cleaned on 2026-04-06. A full audit (PR #3627) found 9 other chains with dupes totaling 9,663 pairs.
- **Priority order:** base, arbitrum, polygon, optimism, bsc, then remaining chains.
- **Related issues:** #3623 (audit tracker), #3566 (root cause — pred filter parity bug, fixed by PR #3622).

## Scale Reference

Order-of-magnitude reference for `GOLD.EVM.TOKEN_TRANSFERS`. Refreshed periodically from production; treat quantitative values as indicative, not authoritative — re-validate against `QUERY_HISTORY` + `INFORMATION_SCHEMA.TABLES` when planning a backfill, a warehouse re-size, or a partition-pruning estimate.

| Metric | Order-of-magnitude |
|--------|--------------------|
| Total rows | tens of billions (10^10) |
| 3-day incremental (~26 chains) | low hundreds of millions of rows; tens of seconds CTAS+DELETE+INSERT |
| Partitions | hundreds of thousands |
| Cluster key | `(artemis_chain_id, block_date)` |
| Orphan cleanup (when 0 orphans) | sub-second |
| Orphan cleanup (global, hundreds of artemis_event_ids) | tens of seconds (scans all partitions) |
| Orphan cleanup (1-chain scope, hundreds of artemis_event_ids) | minutes (cluster-pruned) |
| CTE new-chain check (`SELECT DISTINCT chain`) | tens of seconds (full table scan, unavoidable) |
