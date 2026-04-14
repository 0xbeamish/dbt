---
name: materialize-decoded-events-for-chain
description: Use when running fact_evm_decoded_events for a specific chain — checks prerequisites (events in unified table, metadata dim matches), ensures watermark rows exist, runs the model with only_run_chains, reports decode results.
---

# Materialize Decoded Events for Chain

Run `fact_evm_decoded_events` for a specific chain after it has been enabled in the unified `GOLD.EVM.FACT_EVENTS` table.

## Arguments

- `chain` (required): Chain name

## Workflow

### Step 1: Check prerequisites

**Chain has events in unified table:**
```sql
SELECT COUNT(*) as event_count, MIN(block_date) as earliest, MAX(block_date) as latest
FROM GOLD.EVM.FACT_EVENTS
WHERE chain = '<chain>'
LIMIT 1;
```

If 0 rows: STOP. Chain needs to be enabled in combined EVM first (`/configure-chain-for-combined-evm` + `/materialize-combined-evm-for-chain`).

**Metadata dim has matching topics:**
```sql
SELECT COUNT(*) as matchable_events
FROM GOLD.EVM.FACT_EVENTS e
INNER JOIN GOLD.EVENTS_METADATA.EVENTS ed
    ON e.topic_0 = ed.topic_zero
    AND (array_size(e.topics) - 1) = ed.indexed_topic_count
    AND ed.is_current = TRUE
WHERE e.chain = '<chain>'
LIMIT 1;
```

Report the matchable count. If 0, warn that no events will be decoded (chain may have only unclassified events).

### Step 2: Check watermark

```sql
SELECT chain, synced_through_ts, last_synced_at
FROM CORE.REGISTRY.METADATA_RECENCY
WHERE dimension_name = 'events_metadata'
  AND consumer_model = 'decoded_events'
  AND chain = '<chain>'
LIMIT 1;
```

If no row exists, run `int_metadata_recency` first:
```bash
cd ~/dbt/nextgen_dbt && source syncenv && dbt run -s int_metadata_recency
```

### Step 3: Check current decoded events count

```sql
SELECT COUNT(*) as current_decoded
FROM GOLD.EVM.DECODED_EVENTS
WHERE chain = '<chain>'
LIMIT 1;
```

If already > 0, inform user that data exists. Ask whether to proceed (will process lookback window only) or skip.

### Step 4: Run decoded events

```bash
cd ~/dbt/nextgen_dbt && source syncenv && dbt run -s fact_evm_decoded_events --vars '{"only_run_chains": ["<chain>"]}'
```

**NEVER use `--target prod`.**

For new chains (0 existing rows), the model's chain detection will automatically trigger a full backfill for this chain.

### Step 5: Verify

```sql
SELECT COUNT(*) as decoded_rows
FROM GOLD.EVM.DECODED_EVENTS
WHERE chain = '<chain>'
LIMIT 1;
```

### Step 6: Report

```
## Decoded Events Materialization: <chain>

Prerequisites:
- Events in unified: <N> rows (<earliest> to <latest>)
- Dim-matchable events: <N>

Results:
- Decoded rows: <N> (was <previous_count>)
- Time elapsed: <duration>

Recommended next step: /validate-decoded-events-for-chain <chain>
```

## Key Rules

- Always use `/dbt` skill for dbt commands
- Always use `/snowflake-query` skill for SQL queries
- **NEVER** run with `--target prod`
- New chains are auto-detected — no manual fully_backfill_chains needed
- If data already exists, the model runs a 3-day lookback (not full backfill)
- Reference: `nextgen_dbt/models/core/evm/CLAUDE.md` for detection system details
