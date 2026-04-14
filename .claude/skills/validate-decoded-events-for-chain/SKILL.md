---
name: validate-decoded-events-for-chain
description: Use when validating fact_evm_decoded_events output for a chain — checks coverage, join completeness, decode quality, data integrity, duplicates, pipeline health, and watermark status.
---

# Validate Decoded Events for Chain

Validates `fact_evm_decoded_events` output for a specific chain after onboarding or full refresh. Run this after enabling a chain in `decoded_events_enabled_chains()` and running the model.

**Argument:** `$ARGUMENTS` (chain name, e.g., `ink`, `ethereum`)

---

## Setup

```bash
cd ~/dbt/nextgen_dbt
```

**SQL execution:** Use `snowsql -c artemis` for all queries.

**Table locations:**
- Nextgen core tables: `GOLD.EVM.<TABLE>` (e.g., `GOLD.EVM.DECODED_EVENTS`, `GOLD.EVM.FACT_EVENTS`, `GOLD.EVM.TOKEN_TRANSFERS`)
- Nextgen per-chain Gold tables: `GOLD.<CHAIN>.<TABLE>` (e.g., `GOLD.TEMPO.FACT_EVENTS`)
- Nextgen views: `GOLD.EVM.VW_*` (e.g., `GOLD.EVM.VW_TOKEN_TRANSFERS_ENRICHED`)
- Nextgen dimensions: `GOLD.EVENTS_METADATA.EVENTS`, `GOLD.CHAINS_METADATA.*`
- Nextgen registry: `CORE.REGISTRY.METADATA_RECENCY`
- Legacy tables: `PC_DBT_DB.PROD.FACT_<CHAIN>_<TYPE>` (e.g., `PC_DBT_DB.PROD.FACT_TEMPO_DECODED_EVENTS`)
- Legacy models live in `~/dbt/models/staging/<entity>/` with names like `fact_<chain>_decoded_events.sql`

---

## Phase 1: Coverage Validation

### Step 1.1: Date Range and Row Counts

Compare decoded_events against fact_events for this chain:

```sql
SELECT
    'fact_events' as source,
    MIN(block_date) as min_date,
    MAX(block_date) as max_date,
    COUNT(DISTINCT block_date) as distinct_dates,
    COUNT(*) as total_rows
FROM GOLD.EVM.FACT_EVENTS
WHERE chain = '<chain>'
UNION ALL
SELECT
    'decoded_events',
    MIN(block_date),
    MAX(block_date),
    COUNT(DISTINCT block_date),
    COUNT(*)
FROM GOLD.EVM.DECODED_EVENTS
WHERE chain = '<chain>';
```

**Expected:** Same date range, same date count. Decoded rows < source rows (not all events match the dim).

### Step 1.2: Daily Row Count Comparison (Recent Window)

Verify decoded rows exactly match dim-matchable rows:

```sql
SELECT
    fe.block_date,
    fe.source_rows,
    de.decoded_rows,
    dim.dim_matchable_rows,
    de.decoded_rows - dim.dim_matchable_rows as decoded_vs_matchable_diff
FROM (
    SELECT block_date, COUNT(*) as source_rows
    FROM GOLD.EVM.FACT_EVENTS WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 7
    GROUP BY block_date
) fe
JOIN (
    SELECT block_date, COUNT(*) as decoded_rows
    FROM GOLD.EVM.DECODED_EVENTS WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 7
    GROUP BY block_date
) de ON fe.block_date = de.block_date
JOIN (
    SELECT e.block_date, COUNT(*) as dim_matchable_rows
    FROM GOLD.EVM.FACT_EVENTS e
    INNER JOIN GOLD.EVENTS_METADATA.EVENTS ed
        ON e.topic_0 = ed.topic_zero
        AND (array_size(e.topics) - 1) = ed.indexed_topic_count
        AND ed.is_current = TRUE
    WHERE e.chain = '<chain>' AND e.block_date >= CURRENT_DATE - 7
    GROUP BY e.block_date
) dim ON fe.block_date = dim.block_date
ORDER BY fe.block_date DESC;
```

**Expected:** `decoded_vs_matchable_diff = 0` on every row.

### Step 1.3: Date Gap Check

Verify no missing dates in the middle of the range:

```sql
WITH date_range AS (
    SELECT MIN(block_date) as min_d, MAX(block_date) as max_d
    FROM GOLD.EVM.DECODED_EVENTS WHERE chain = '<chain>'
),
expected_dates AS (
    SELECT DATEADD(day, seq4(), min_d) as expected_date
    FROM date_range, TABLE(GENERATOR(ROWCOUNT => 2000))
    WHERE DATEADD(day, seq4(), min_d) <= max_d
),
actual_dates AS (
    SELECT DISTINCT block_date FROM GOLD.EVM.DECODED_EVENTS WHERE chain = '<chain>'
)
SELECT e.expected_date as missing_date
FROM expected_dates e
LEFT JOIN actual_dates a ON e.expected_date = a.block_date
WHERE a.block_date IS NULL
ORDER BY missing_date
LIMIT 20;
```

**Expected:** Zero rows (no gaps). If gaps exist, investigate whether fact_events also has the gap (source issue) or only decoded_events (pipeline issue).

---

## Phase 2: Join Completeness

### Step 2.1: Missing Decoded Events

Events that match the dim but are NOT in decoded_events (should be zero):

```sql
SELECT
    e.topic_0,
    ed.event_name,
    ed.event_category,
    ed.event_type,
    COUNT(*) as missing_rows
FROM GOLD.EVM.FACT_EVENTS e
INNER JOIN GOLD.EVENTS_METADATA.EVENTS ed
    ON e.topic_0 = ed.topic_zero
    AND (array_size(e.topics) - 1) = ed.indexed_topic_count
    AND ed.is_current = TRUE
LEFT JOIN GOLD.EVM.DECODED_EVENTS de
    ON e.transaction_hash = de.transaction_hash
    AND e.event_index = de.event_index
    AND e.artemis_chain_id = de.artemis_chain_id
WHERE e.chain = '<chain>'
    AND e.block_date >= CURRENT_DATE - 3
    AND de.transaction_hash IS NULL
GROUP BY 1, 2, 3, 4
ORDER BY missing_rows DESC
LIMIT 20;
```

**Expected:** Zero rows.

### Step 2.2: Orphan Check

Decoded rows with no upstream source (should be zero):

```sql
SELECT COUNT(*) as orphan_rows
FROM GOLD.EVM.DECODED_EVENTS de
LEFT JOIN GOLD.EVM.FACT_EVENTS fe
    ON de.transaction_hash = fe.transaction_hash
    AND de.event_index = fe.event_index
    AND de.artemis_chain_id = fe.artemis_chain_id
    AND fe.block_date = de.block_date
WHERE de.chain = '<chain>'
    AND de.block_date >= CURRENT_DATE - 3
    AND fe.transaction_hash IS NULL;
```

**Expected:** Zero.

---

## Phase 3: Decode Quality

### Step 3.1: Decode Success Rate

```sql
SELECT
    decoded_log_status,
    COUNT(*) as cnt,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER(), 2) as pct
FROM GOLD.EVM.DECODED_EVENTS
WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 3
GROUP BY 1
ORDER BY 1;
```

**Expected:** >= 99% success. 0.1% failure is normal (malformed log data).

### Step 3.2: Failure Analysis

If failures exist, identify which events fail most:

```sql
SELECT
    event_name,
    topic_0,
    COUNT(*) as fail_count
FROM GOLD.EVM.DECODED_EVENTS
WHERE chain = '<chain>'
    AND block_date >= CURRENT_DATE - 7
    AND decoded_log_status = FALSE
GROUP BY 1, 2
ORDER BY fail_count DESC
LIMIT 10;
```

### Step 3.3: Event Category Breakdown

Sanity check the dim join is producing expected categories. Note: `event_category` and `event_type` are NOT on the decoded_events base table — they live on the dim. Must join to `GOLD.EVENTS_METADATA.EVENTS` to get them:

```sql
SELECT
    ed.event_category,
    ed.event_type,
    COUNT(*) as cnt,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER(), 2) as pct
FROM GOLD.EVM.DECODED_EVENTS de
INNER JOIN GOLD.EVENTS_METADATA.EVENTS ed
    ON de.topic_0 = ed.topic_zero
    AND de.indexed_topic_count = ed.indexed_topic_count
    AND ed.is_current = TRUE
WHERE de.chain = '<chain>' AND de.block_date >= CURRENT_DATE - 3
GROUP BY 1, 2
ORDER BY cnt DESC
LIMIT 20;
```

**Expected:** `token_transfer` category should be present. Distribution should look reasonable for the chain.

---

## Phase 4: Data Integrity

### Step 4.1: NULL Checks on Critical Columns

```sql
SELECT
    COUNT(*) as total,
    COUNT_IF(transaction_hash IS NULL) as null_tx_hash,
    COUNT_IF(event_index IS NULL) as null_event_idx,
    COUNT_IF(artemis_chain_id IS NULL) as null_chain_id,
    COUNT_IF(block_date IS NULL) as null_block_date,
    COUNT_IF(decoded_log IS NULL) as null_decoded_log,
    COUNT_IF(decoded_log_status IS NULL) as null_decode_status,
    COUNT_IF(source_row_hash IS NULL) as null_src_hash,
    COUNT_IF(pre_enrichment_hash IS NULL) as null_pre_hash
FROM GOLD.EVM.DECODED_EVENTS
WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 3;
```

**Expected:** All NULL counts = 0.

### Step 4.2: Duplicate Check (Full History)

Run on a sized-up warehouse (2XL+) — this scans the chain's full history.
Dupes self-reinforce through the existing_decoded LEFT JOIN, so even a small
number of dupes will persist and multiply on every incremental run until cleaned.

```sql
USE WAREHOUSE NEXTGEN_EVM_2XL;

-- Global dupe count for the chain
SELECT COUNT(*) as total_dupe_pairs
FROM (
    SELECT transaction_hash, event_index, artemis_chain_id
    FROM GOLD.EVM.DECODED_EVENTS
    WHERE chain = '<chain>'
    GROUP BY 1, 2, 3
    HAVING COUNT(*) > 1
);
```

If dupes are found, get the date distribution:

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

**Expected:** Zero dupe pairs. Any dupes are CRITICAL — they self-reinforce on every run.

**If dupes found:** Dedup in Snowflake (see Phase 6.5), then re-run the chain to verify clean.

### Step 4.3: Hash Chain Integrity (Spot Check)

Verify upstream_source_row_hash matches the source:

```sql
SELECT COUNT(*) as hash_mismatches
FROM GOLD.EVM.DECODED_EVENTS de
JOIN GOLD.EVM.FACT_EVENTS fe
    ON de.transaction_hash = fe.transaction_hash
    AND de.event_index = fe.event_index
    AND de.artemis_chain_id = fe.artemis_chain_id
    AND fe.block_date = de.block_date
WHERE de.chain = '<chain>'
    AND de.block_date = CURRENT_DATE - 1
    AND de.upstream_source_row_hash != fe.source_row_hash;
```

**Expected:** Zero.

---

## Phase 5: Metadata & Pipeline Health

### Step 5.1: Check Recency Watermark

```sql
SELECT chain, synced_through_ts, last_synced_at
FROM CORE.REGISTRY.METADATA_RECENCY
WHERE dimension_name = 'events_metadata'
  AND consumer_model = 'decoded_events'
  AND chain = '<chain>';
```

**Expected:** `synced_through_ts` should be recent (within last few hours if model just ran). `last_synced_at` should match the model run time.

### Step 5.2: Watermark vs Freshness Divergence

<!-- TODO: The CROSS JOIN subqueries do full-table MAX(block_date) scans filtered only by chain.
     On large chains (ethereum, arbitrum) these are expensive. Adding block_date >= CURRENT_DATE - 30
     would be much cheaper and still diagnostic. Keeping full scans for now for correctness
     (a chain with only old data would show wrong max_date with a window filter). -->

Compare the watermark against actual data freshness:

```sql
SELECT
    mr.chain,
    mr.synced_through_ts as watermark,
    mr.last_synced_at as last_synced,
    de.max_date as data_max_date,
    fe.max_date as upstream_max_date,
    DATEDIFF(day, de.max_date, CURRENT_DATE) as days_stale,
    CASE
        WHEN DATEDIFF(day, de.max_date, CURRENT_DATE) > 3
             AND DATEDIFF(day, fe.max_date, CURRENT_DATE) > 3
        THEN 'UPSTREAM STALE — fact_events also behind'
        WHEN DATEDIFF(day, de.max_date, CURRENT_DATE) > 3
             AND mr.last_synced_at > DATEADD(day, -2, CURRENT_TIMESTAMP())
        THEN 'DIVERGENT — watermark advancing but data not flowing'
        WHEN DATEDIFF(day, de.max_date, CURRENT_DATE) > 3
        THEN 'STALE — pipeline not running'
        ELSE 'OK'
    END as health_status
FROM CORE.REGISTRY.METADATA_RECENCY mr
CROSS JOIN (
    SELECT MAX(block_date) as max_date
    FROM GOLD.EVM.DECODED_EVENTS WHERE chain = '<chain>'
) de
CROSS JOIN (
    SELECT MAX(block_date) as max_date
    FROM GOLD.EVM.FACT_EVENTS WHERE chain = '<chain>'
) fe
WHERE mr.dimension_name = 'events_metadata'
  AND mr.consumer_model = 'decoded_events'
  AND mr.chain = '<chain>';
```

**Expected:** `health_status = 'OK'`. If UPSTREAM STALE, the problem is in fact_events ingestion (Goldsky/Flipside/Dune), not the decoded_events pipeline. If DIVERGENT, the model runs but produces no rows — investigate dim join, has_event_data, or detection window.

---

## Phase 6: Root Cause Diagnosis

**This phase runs ONLY when earlier phases detected issues.** For each issue found, trace the root cause using the decision trees below. Skip this phase entirely if all prior phases passed.

### 6.1: Stale Data (max_date behind by >3 days)

When Step 1.1 shows decoded_events max_date is significantly behind:

```sql
-- Trace staleness through the pipeline
SELECT
    'fact_events' as table_name, MAX(block_date) as max_date
FROM GOLD.EVM.FACT_EVENTS WHERE chain = '<chain>'
UNION ALL
SELECT 'decoded_events', MAX(block_date)
FROM GOLD.EVM.DECODED_EVENTS WHERE chain = '<chain>';
```

**Decision tree:**
- If fact_events is stale → upstream ingestion issue (Goldsky/Flipside/Dune). Not a decoded_events problem.
- If fact_events is current but decoded_events is stale → decoded_events pipeline issue. Check:
  1. Step 5.2 (watermark divergence)
  2. Is the chain enabled in `evm_chains_config()`?
  3. Does `only_run_chains` exclude this chain in the Dagster config?
  4. Does the CTE filter lookback window cover the gap? Try `lookback_days` override.

### 6.2: Date Gaps

When Step 1.3 finds missing dates:

```sql
-- For each gap date, check if fact_events also has a gap
WITH de_gap_dates AS (
    -- paste gap dates from Step 1.3 results
    SELECT column1 as gap_date FROM VALUES
        ('2026-03-24'::DATE)
        -- add more dates as needed
)
SELECT
    g.gap_date,
    COALESCE(fe.fe_count, 0) as fact_events_rows,
    CASE
        WHEN COALESCE(fe.fe_count, 0) = 0 THEN 'SOURCE GAP — fact_events also missing this date'
        ELSE 'PIPELINE GAP — fact_events has data but decoded_events does not'
    END as root_cause
FROM de_gap_dates g
LEFT JOIN (
    SELECT block_date, COUNT(*) as fe_count
    FROM GOLD.EVM.FACT_EVENTS
    WHERE chain = '<chain>'
    GROUP BY block_date
) fe ON g.gap_date = fe.block_date
ORDER BY g.gap_date;
```

**Decision tree:**
- SOURCE GAP → upstream ingestion issue. Check Goldsky/Flipside/Dune data availability for these dates.
- PIPELINE GAP → decoded_events skipped these dates. Fix: `fully_backfill_chains: ["<chain>"]` or `lookback_days: N` to cover the gap.

### 6.3: Missing Decoded Events (dim-matchable but not decoded)

When Step 2.1 finds events in fact_events that match the dim but aren't in decoded_events:

```sql
-- Are the missing events from specific topic_0s?
SELECT
    e.topic_0,
    ed.event_name,
    ed.event_category,
    COUNT(*) as missing_rows
FROM GOLD.EVM.FACT_EVENTS e
INNER JOIN GOLD.EVENTS_METADATA.EVENTS ed
    ON e.topic_0 = ed.topic_zero
    AND (array_size(e.topics) - 1) = ed.indexed_topic_count
    AND ed.is_current = TRUE
LEFT JOIN GOLD.EVM.DECODED_EVENTS de
    ON e.transaction_hash = de.transaction_hash
    AND e.event_index = de.event_index
    AND e.artemis_chain_id = de.artemis_chain_id
    AND de.block_date = e.block_date
WHERE e.chain = '<chain>'
    AND e.block_date >= CURRENT_DATE - 3
    AND de.transaction_hash IS NULL
GROUP BY 1, 2, 3
ORDER BY missing_rows DESC
LIMIT 20;
```

**Decision tree:**
- Missing events are ALL from recently-added dim entries → detection hasn't picked them up yet. Wait for next run or force with `fully_backfill_events`.
- Missing events span many topic_0s on specific dates → those dates weren't processed. Check gap diagnosis (6.2).
- Missing events are from a specific category → check if a filter is excluding them (e.g., `has_event_data` for override-path chains).

### 6.4: Orphan Rows (decoded_events with no upstream fact_events)

When Step 2.2 finds orphans:

```sql
-- Which dates have orphans?
SELECT de.block_date, COUNT(*) as orphan_count
FROM GOLD.EVM.DECODED_EVENTS de
LEFT JOIN GOLD.EVM.FACT_EVENTS fe
    ON de.transaction_hash = fe.transaction_hash
    AND de.event_index = fe.event_index
    AND de.artemis_chain_id = fe.artemis_chain_id
    AND fe.block_date = de.block_date
WHERE de.chain = '<chain>'
    AND de.block_date >= CURRENT_DATE - 7
    AND fe.transaction_hash IS NULL
GROUP BY de.block_date
ORDER BY de.block_date;
```

**Decision tree:**
- Orphans cluster on 1-2 dates → fact_events was re-processed and those dates lost data, orphaning decoded_events. Fix: backfill fact_events, then re-run decoded_events with `fully_backfill_chains`.
- Orphans spread across many dates → systemic issue. Check if fact_events had a schema change or full refresh.

### 6.5: Duplicates

When Step 4.2 finds duplicates:

**CRITICAL:** Dupes in decoded_events are self-reinforcing. The `existing_decoded` CTE
reads from `{{ this }}` via LEFT JOIN — duplicate rows fan out, propagating into staging,
which the INSERT writes back. Every incremental run perpetuates them. They must be cleaned
externally, then the GROUP BY guard in `existing_decoded` prevents recurrence.

**Identify which events are duped:**

```sql
SELECT topic_0, indexed_topic_count, COUNT(*) as row_count,
       COUNT(*) - COUNT(DISTINCT source_row_hash) as extra_copies
FROM GOLD.EVM.DECODED_EVENTS
WHERE chain = '<chain>'
GROUP BY 1, 2
HAVING COUNT(*) != COUNT(DISTINCT source_row_hash)
ORDER BY extra_copies DESC
LIMIT 20;
```

**Fix — choose approach based on chain size:**

**Option A: Targeted dedup (RECOMMENDED for chains with >5B rows — bsc, polygon, base, arbitrum, etc.):**

Only touches the duplicated rows. Avoids full-table CTAS which spills to disk and can fail on large chains.

```sql
USE WAREHOUSE NEXTGEN_EVM_2XL;

-- Step 1: Find just the duplicate keys
CREATE OR REPLACE TEMPORARY TABLE _<chain>_dupe_keys AS
SELECT transaction_hash, event_index, artemis_chain_id
FROM GOLD.EVM.DECODED_EVENTS
WHERE chain = '<chain>'
GROUP BY 1, 2, 3
HAVING COUNT(*) > 1;

-- Step 2: Save deduplicated versions of ONLY the duped rows
CREATE OR REPLACE TEMPORARY TABLE _<chain>_dupe_fixes AS
SELECT d.*
FROM GOLD.EVM.DECODED_EVENTS d
INNER JOIN _<chain>_dupe_keys k
    ON d.transaction_hash = k.transaction_hash
    AND d.event_index = k.event_index
    AND d.artemis_chain_id = k.artemis_chain_id
WHERE d.chain = '<chain>'
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY d.transaction_hash, d.event_index, d.artemis_chain_id
    ORDER BY d.processed_at DESC
) = 1;

-- Step 3: Delete ONLY the duped rows (both copies)
DELETE FROM GOLD.EVM.DECODED_EVENTS d
USING _<chain>_dupe_keys k
WHERE d.transaction_hash = k.transaction_hash
  AND d.event_index = k.event_index
  AND d.artemis_chain_id = k.artemis_chain_id
  AND d.chain = '<chain>';

-- Step 4: Insert back the clean single copies
INSERT INTO GOLD.EVM.DECODED_EVENTS SELECT * FROM _<chain>_dupe_fixes;

-- Step 5: Verify
SELECT COUNT(*) as remaining_dupe_pairs
FROM (
    SELECT transaction_hash, event_index, artemis_chain_id
    FROM GOLD.EVM.DECODED_EVENTS
    WHERE chain = '<chain>'
    GROUP BY 1, 2, 3
    HAVING COUNT(*) > 1
);
```

**Option B: Full-table CTAS (OK for chains with <5B rows):**

Simpler but copies all rows. Will spill and fail on large chains (BSC at 44B failed on 3XL with 22TB spill).

```sql
USE WAREHOUSE NEXTGEN_EVM_2XL;

-- Step 1: Create clean deduped copy
CREATE OR REPLACE TEMPORARY TABLE _<chain>_decoded_deduped AS
SELECT *
FROM GOLD.EVM.DECODED_EVENTS
WHERE chain = '<chain>'
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY transaction_hash, event_index, artemis_chain_id
    ORDER BY processed_at DESC
) = 1;

-- Step 2: Delete all chain rows
DELETE FROM GOLD.EVM.DECODED_EVENTS WHERE chain = '<chain>';

-- Step 3: Insert clean rows back
INSERT INTO GOLD.EVM.DECODED_EVENTS SELECT * FROM _<chain>_decoded_deduped;

-- Step 4: Verify
SELECT COUNT(*) as remaining_dupe_pairs
FROM (
    SELECT transaction_hash, event_index, artemis_chain_id
    FROM GOLD.EVM.DECODED_EVENTS
    WHERE chain = '<chain>'
    GROUP BY 1, 2, 3
    HAVING COUNT(*) > 1
);
```

**IMPORTANT:** All steps must run in the same session — temp tables are session-scoped.
If your session drops between steps, the temp table is lost. Snowflake UI can show
"Something went wrong" on long-running queries while the query continues server-side —
check Query History to confirm status before re-running.

**Timing expectations (on 2XL/3XL):**
- Option A (targeted): Minutes regardless of chain size (only touches duped rows)
- Option B CTAS: ~3 min per 1B rows. Chains >20B rows can take 1+ hours.
- INSERT back: ~25 min for 22B rows, proportional for smaller chains.
- DELETE (full chain): seconds (metadata-only operation).

**Concurrency:** Snowflake MVCC allows dedup on multiple chains in parallel worksheets
safely. Reads see a consistent snapshot from before concurrent writes started.

**After dedup:** Always check `GOLD.EVM.TOKEN_TRANSFERS` for cascaded dupes on the same
chain. Decoded_events dupes can propagate downstream.

After cleanup, re-run Step 4.2 to verify zero dupes. Then run a normal incremental
to confirm the GROUP BY guard in `existing_decoded` prevents recurrence.

---

## Phase 7: Triage Summary

**Generate this section ONLY when Phase 6 identified issues.** For each issue, produce a triage entry:

```markdown
### Issue: <one-line description>

| Field | Value |
|-------|-------|
| **Severity** | CRITICAL / HIGH / LOW |
| **Chain** | <chain> |
| **Root Cause** | <diagnosis from Phase 6> |
| **Impact** | <what downstream consumers see — decoded_events feeds token_transfers, so gaps cascade> |
| **Fix Type** | Code change / Operational (dbt run) / Upstream (ingestion) |
| **Fix Command** | `<exact command or code change needed>` |
| **Downstream Impact** | <does token_transfers need re-run after this fix?> |
| **Verification** | `<query to confirm the fix worked>` |
```

**Severity guide:**
- **CRITICAL:** Data gap cascading to token_transfers (missing decoded events = missing token transfers)
- **HIGH:** Data quality issue (duplicates, orphans, decode failures >1%)
- **LOW:** Cosmetic or contained issues (orphans on old dates, minor decode failures)

**Downstream cascade note:** Decoded events feeds token_transfers. Any gap or data issue in decoded_events will cascade downstream. When diagnosing, always note whether token_transfers also needs attention after the fix.

---

## Validation Report

Save to: `nextgen_dbt/documentation/migration_validation_reports/decoded_events/<chain>_decoded_events_validation.md`

```markdown
# Decoded Events Validation: <CHAIN>

**Date:** YYYY-MM-DD
**Status:** PASS / FAIL

## Coverage
- Date range: <min> to <max> (<N> days)
- Total rows: <N> decoded / <N> source (<pct>% decode coverage)
- Date gaps: None / <list>

## Join Completeness
- Decoded vs dim-matchable diff: 0 on all dates
- Missing decoded events: 0
- Orphan rows: 0

## Decode Quality
- Success rate: <pct>% (<N> failures)
- Top failing events: <list or "N/A">

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Hash chain integrity: Verified

## Pipeline Health
- Recency watermark: <timestamp>
- Last synced: <timestamp>
- Watermark vs freshness: OK / DIVERGENT / UPSTREAM STALE / STALE

## Triage (if issues found)

For each issue, include:

| Field | Value |
|-------|-------|
| **Severity** | CRITICAL / HIGH / LOW |
| **Root Cause** | <one-line diagnosis from Phase 6> |
| **Impact** | <what downstream consumers see — decoded_events feeds token_transfers> |
| **Fix Type** | Code change / Operational (dbt run) / Upstream (ingestion) |
| **Fix Command** | `<exact command needed>` |
| **Downstream Impact** | <does token_transfers also need re-run?> |
| **Verification** | `<query to confirm the fix worked>` |
```
