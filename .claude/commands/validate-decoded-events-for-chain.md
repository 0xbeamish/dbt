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

### Step 4.2: Duplicate Check

```sql
SELECT
    transaction_hash, event_index, artemis_chain_id, COUNT(*) as dupes
FROM GOLD.EVM.DECODED_EVENTS
WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 7
GROUP BY 1, 2, 3
HAVING COUNT(*) > 1
LIMIT 10;
```

**Expected:** Zero rows.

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

## Phase 5: Metadata Recency

### Step 5.1: Check Recency Watermark

```sql
SELECT chain, synced_through_ts, last_synced_at
FROM CORE.REGISTRY.METADATA_RECENCY
WHERE dimension_name = 'events_metadata'
  AND consumer_model = 'decoded_events'
  AND chain = '<chain>';
```

**Expected:** `synced_through_ts` should be recent (within last few hours if model just ran). `last_synced_at` should match the model run time.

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

## Metadata
- Recency watermark: <timestamp>
- Last synced: <timestamp>
```
