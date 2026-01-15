# Chain-Aware Incrementals: Practical Examples

Step-by-step examples for common scenarios.

---

## Example 1: Daily Production Run

**Scenario**: Normal incremental run for all EVM fact tables

**Steps**:
```bash
# Single command runs all fact tables + registry
dbt run --selector evm_facts_with_registry

# Or run specific fact type
dbt run --selector evm_blocks_with_registry
```

**What happens**:
1. Compilation queries registry for existing chains
2. All chains in registry use incremental (`where block_date >= -4d`)
3. Fact tables run first (process last 4 days)
4. Registry runs second (updates counts)

**Expected output**:
```
[RUN] fact_evm_blocks.................................... [SUCCESS in 30s]
[RUN] fact_evm_events.................................... [SUCCESS in 45s]
[RUN] fact_evm_traces.................................... [SUCCESS in 60s]
[RUN] fact_evm_transactions.............................. [SUCCESS in 40s]
[RUN] int_evm_fact_chain_registry........................ [SUCCESS in 5s]

Completed successfully
```

**Verify**:
```sql
-- Check registry updated
SELECT
    fact_type,
    COUNT(*) as chains,
    MAX(last_processed_at) as last_update
FROM CORE.EVM.fact_evm_chain_registry
GROUP BY fact_type;

-- Should show update within last few minutes
```

---

## Example 2: Adding a New Chain (Base)

**Scenario**: Add Base chain to existing pipeline

### Step 1: Update Configuration

**Edit `dbt_project.yml`**:
```yaml
vars:
  evm_chains:
    - name: "ethereum"
      model_ref: "gold_ethereum"
      fact_types: ["blocks", "events", "traces", "transactions"]

    - name: "kaia"
      model_ref: "gold_kaia"
      fact_types: ["blocks", "events", "traces", "transactions"]

    - name: "abstract"
      model_ref: "gold_abstract"
      fact_types: ["blocks", "events", "transactions"]

    # NEW CHAIN
    - name: "base"
      model_ref: "gold_base"
      fact_types: ["blocks", "events", "transactions"]
```

**Edit `macros/helpers/get_artemis_chain_id_map.sql`**:
```sql
{% macro get_artemis_chain_id_map() %}
    {{ return({
        'ethereum': 'f38cb808e213b4972ff42b8af9a04bf6',
        'kaia': 'd9545e96092966f6949d02c0f0bddc3b',
        'abstract': '4e7e8dc2e39f42419f35f5b3f4d9df09',
        'base': '8453c0d9e1a4b2c8f5e6d7a3b9c1f0e2'  # Add Base chain ID
    }) }}
{% endmacro %}
```

### Step 2: Test Predicates

```bash
# Verify new chain will be detected
dbt run-operation test_fact_predicates --args '{"fact_type": "blocks"}'
```

**Expected output** (see Scenario 4):
```
SCENARIO 4: New Chain Detection (chain not in registry)

SOURCE CTEs (conceptual for new 'base' chain):
  -- ETHEREUM (existing in registry)
  where gb_ethereum.block_date >= dateadd(day, -4, sysdate())

  -- BASE (NEW CHAIN - not in registry)
  where 1=1  -- Full load (all historical data)
```

### Step 3: Run First Load

```bash
# Run blocks first (smallest dataset to test)
dbt run --selector evm_blocks_with_registry
```

**What happens**:
- Compilation: Registry queried, 'base' not found
- Execution: Base gets full load (all historical blocks)
- Registry: Updates to include base with record count

**Monitor progress**:
```sql
-- Check base loading in real-time
SELECT
    COUNT(*) as blocks_loaded,
    MIN(block_date) as earliest,
    MAX(block_date) as latest
FROM GOLD.EVM.fact_blocks
WHERE artemis_chain_id = '8453c0d9e1a4b2c8f5e6d7a3b9c1f0e2';

-- Refresh every 30 seconds to see progress
```

### Step 4: Load Other Fact Types

```bash
# Load events
dbt run --selector evm_events_with_registry

# Load transactions
dbt run --selector evm_transactions_with_registry

# Traces if supported
dbt run --selector evm_traces_with_registry
```

### Step 5: Verify Base in Registry

```sql
SELECT
    fact_type,
    record_count,
    first_seen_at,
    last_seen_at,
    last_processed_at
FROM CORE.EVM.fact_evm_chain_registry
WHERE artemis_chain_id = '8453c0d9e1a4b2c8f5e6d7a3b9c1f0e2'
ORDER BY fact_type;
```

**Expected**:
```
fact_type    | record_count | first_seen_at | last_seen_at | last_processed_at
blocks       | 5,000,000    | 2023-01-01    | 2025-01-14   | 2025-01-14 10:30:00
events       | 25,000,000   | 2023-01-01    | 2025-01-14   | 2025-01-14 10:45:00
transactions | 8,000,000    | 2023-01-01    | 2025-01-14   | 2025-01-14 11:00:00
```

### Step 6: Next Run (Base Now Incremental)

```bash
# Next daily run
dbt run --selector evm_facts_with_registry
```

**What happens**:
- Compilation: Registry now includes base
- Execution: Base uses incremental (`where block_date >= -4d`)
- Base now in steady state (incremental mode)

---

## Example 3: Data Quality Issue - Force Ethereum Reload

**Scenario**: Discovered data quality issue in Ethereum blocks for last 30 days

### Step 1: Verify Issue

```sql
-- Check for missing blocks
SELECT
    DATE_TRUNC('day', block_date) as day,
    COUNT(*) as blocks,
    MAX(block_number) - MIN(block_number) + 1 as expected_blocks,
    COUNT(*) - (MAX(block_number) - MIN(block_number) + 1) as missing
FROM GOLD.EVM.fact_blocks
WHERE artemis_chain_id = 'f38cb808e213b4972ff42b8af9a04bf6'  -- Ethereum
  AND block_date >= DATEADD(day, -30, CURRENT_DATE)
GROUP BY 1
HAVING missing != 0
ORDER BY 1 DESC;
```

### Step 2: Widen Lookback Window

**Option A**: Temporary wider lookback (if issue is recent)
```bash
# Widen to 30 days temporarily
dbt run --selector evm_blocks_with_registry --vars '{"lookback_days": 30}'
```

**Option B**: Force full reload (if issue is historical)
```bash
# Force full ethereum reload
dbt run --selector evm_blocks_with_registry --vars '{"force_full_chains": ["ethereum"]}'
```

### Step 3: Verify Fix

```sql
-- Recheck for missing blocks
SELECT
    DATE_TRUNC('day', block_date) as day,
    COUNT(*) as blocks,
    MAX(block_number) - MIN(block_number) + 1 as expected_blocks,
    COUNT(*) - (MAX(block_number) - MIN(block_number) + 1) as missing
FROM GOLD.EVM.fact_blocks
WHERE artemis_chain_id = 'f38cb808e213b4972ff42b8af9a04bf6'
  AND block_date >= DATEADD(day, -30, CURRENT_DATE)
GROUP BY 1
ORDER BY 1 DESC;

-- Should show missing = 0 for all days
```

### Step 4: Return to Normal Operations

```bash
# Next run without force_full_chains
dbt run --selector evm_blocks_with_registry
```

---

## Example 4: Cold Start (New Environment)

**Scenario**: Setting up pipeline in new dev/staging environment

### Step 1: Create Registry Scaffold

```bash
# Create empty registry with schema
dbt run --select int_evm_fact_chain_registry --full-refresh
```

**Registry state**: Empty scaffold (0 records)

### Step 2: Initial Fact Table Load

```bash
# Load blocks (registry exists but empty, so all chains use incremental)
dbt run --selector evm_blocks_with_registry --vars '{"lookback_days": 7}'
```

**What happens**:
- Registry queried: No chains found (empty)
- Macro falls back: All chains use incremental (safe default)
- Fact table: Loads last 7 days for all chains
- Registry: Updates with all chains

### Step 3: Historical Backfill (Optional)

If you need full historical data:

```bash
# Force full load for all chains
dbt run --select fact_evm_blocks --full-refresh

# Update registry
dbt run --select int_evm_fact_chain_registry
```

Or force per chain:
```bash
# Load ethereum historical
dbt run --selector evm_blocks_with_registry --vars '{"force_full_chains": ["ethereum"]}'

# Load kaia historical
dbt run --selector evm_blocks_with_registry --vars '{"force_full_chains": ["kaia"]}'

# etc.
```

### Step 4: Load Other Fact Types

```bash
# Events, traces, transactions
dbt run --selector evm_events_with_registry
dbt run --selector evm_traces_with_registry
dbt run --selector evm_transactions_with_registry
```

### Step 5: Verify Complete Setup

```sql
-- Registry should have all chains x fact types
SELECT
    fact_type,
    COUNT(*) as chains,
    SUM(record_count) as total_records
FROM CORE.EVM.fact_evm_chain_registry
GROUP BY fact_type
ORDER BY fact_type;

-- Expected:
-- blocks: 3-4 chains
-- events: 3-4 chains
-- traces: 2-3 chains (not all chains have traces)
-- transactions: 3-4 chains
```

---

## Example 5: Testing Predicates Before Production Run

**Scenario**: Verify predicate logic before expensive production run

### Step 1: Test Normal Incremental

```bash
dbt run-operation test_fact_predicates --args '{"fact_type": "blocks"}'
```

**Review output**:
- Scenario 1: Full refresh behavior
- Scenario 2: Normal incremental (current state)
- Scenario 4: New chain detection logic

### Step 2: Test Forced Chain

```bash
dbt run-operation test_fact_predicates --args '{"fact_type": "blocks"}' \
    --vars '{"force_full_chains": ["ethereum"]}'
```

**Review output**:
- Scenario 3: Forced chain predicates
- Verify compound OR condition present
- Check source CTE has `where 1=1` for ethereum

### Step 3: Verify Compiled SQL

```bash
# Compile with forced chain
dbt compile --select fact_evm_blocks --vars '{"force_full_chains": ["ethereum"]}'

# Review compiled predicates
cat target/compiled/artemis_nextgen/models/chains/evm/all/fact_evm_blocks.sql | grep -A 5 "ETHEREUM"
```

**Expected**:
```sql
-- ETHEREUM: gold_ethereum_blocks (FORCED)
select * from GOLD.ETHEREUM.fact_blocks gb_ethereum
where 1=1  -- Full load
```

### Step 4: Dry Run (Compile Only)

```bash
# Compile all models without running
dbt compile --selector evm_facts_with_registry --vars '{"force_full_chains": ["ethereum"]}'
```

**Review**: Check target/compiled/ for all generated SQL

### Step 5: Production Run

```bash
# Confident predicates are correct, run for real
dbt run --selector evm_blocks_with_registry --vars '{"force_full_chains": ["ethereum"]}'
```

---

## Example 6: Monitoring Production Run

**Scenario**: Monitor long-running production job

### Open Multiple Terminal Windows

**Terminal 1: Run job**
```bash
dbt run --selector evm_facts_with_registry
```

**Terminal 2: Monitor fact table**
```sql
-- Refresh every 30 seconds
SELECT
    artemis_chain_id,
    COUNT(*) as records,
    MAX(block_date) as latest_block,
    MAX(ingested_at) as last_ingested
FROM GOLD.EVM.fact_blocks
WHERE ingested_at >= DATEADD(hour, -1, CURRENT_TIMESTAMP)
GROUP BY artemis_chain_id
ORDER BY last_ingested DESC;
```

**Terminal 3: Monitor Snowflake compute**
```sql
-- Query history (last hour)
SELECT
    query_text,
    database_name,
    warehouse_name,
    execution_status,
    total_elapsed_time / 1000 as elapsed_seconds,
    bytes_scanned / 1024 / 1024 / 1024 as gb_scanned,
    start_time
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE start_time >= DATEADD(hour, -1, CURRENT_TIMESTAMP)
  AND query_text ILIKE '%fact_evm%'
ORDER BY start_time DESC
LIMIT 20;
```

**Terminal 4: Check registry updates**
```sql
-- Refresh every 60 seconds
SELECT
    fact_type,
    MAX(last_processed_at) as last_update,
    DATEDIFF(second, MAX(last_processed_at), CURRENT_TIMESTAMP) as seconds_ago
FROM CORE.EVM.fact_evm_chain_registry
GROUP BY fact_type
ORDER BY last_update DESC;
```

---

## Example 7: Recovering from Failed Run

**Scenario**: Job failed mid-run, need to resume

### Step 1: Identify What Completed

```sql
-- Check registry to see what updated
SELECT
    fact_type,
    last_processed_at,
    DATEDIFF(minute, last_processed_at, CURRENT_TIMESTAMP) as minutes_ago
FROM CORE.EVM.fact_evm_chain_registry
GROUP BY fact_type, last_processed_at
ORDER BY last_processed_at DESC;
```

**Example output**:
```
fact_type    | last_processed_at    | minutes_ago
blocks       | 2025-01-14 10:30:00  | 5          -- ✅ Completed
events       | 2025-01-14 08:15:00  | 140        -- ❌ Old (failed)
traces       | 2025-01-14 08:15:00  | 140        -- ❌ Old (failed)
transactions | 2025-01-14 08:15:00  | 140        -- ❌ Old (failed)
```

### Step 2: Resume Specific Models

```bash
# Run only failed models
dbt run --selector evm_events_with_registry
dbt run --selector evm_traces_with_registry
dbt run --selector evm_transactions_with_registry
```

Or run all except completed:
```bash
# Run all facts, blocks will just update registry
dbt run --selector evm_facts_with_registry
```

### Step 3: Verify All Updated

```sql
SELECT
    fact_type,
    last_processed_at,
    DATEDIFF(minute, last_processed_at, CURRENT_TIMESTAMP) as minutes_ago
FROM CORE.EVM.fact_evm_chain_registry
GROUP BY fact_type, last_processed_at
ORDER BY fact_type;

-- All should show minutes_ago < 10
```

---

## Example 8: Performance Tuning

**Scenario**: Job taking too long, need to optimize

### Step 1: Profile Current Performance

```sql
-- Get baseline metrics
WITH recent_runs AS (
    SELECT
        query_text,
        execution_time / 1000 as seconds,
        bytes_scanned / 1024 / 1024 / 1024 as gb_scanned,
        partitions_scanned,
        partitions_total
    FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
    WHERE query_text ILIKE '%fact_evm_blocks%'
      AND query_text ILIKE '%MERGE%'
      AND start_time >= DATEADD(day, -7, CURRENT_TIMESTAMP)
)
SELECT
    AVG(seconds) as avg_seconds,
    MAX(seconds) as max_seconds,
    AVG(gb_scanned) as avg_gb,
    AVG(partitions_scanned::FLOAT / partitions_total) as avg_scan_pct
FROM recent_runs;
```

### Step 2: Check Clustering

```sql
-- Clustering health
SELECT SYSTEM$CLUSTERING_INFORMATION('GOLD.EVM.fact_blocks');

-- If average_overlap_percent > 50%, recluster:
ALTER TABLE GOLD.EVM.fact_blocks RESUME RECLUSTER;
```

### Step 3: Optimize Lookback

**Before**:
```yaml
# dbt_project.yml
vars:
  lookback_days: 7  # Processing 7 days
```

**After**:
```yaml
vars:
  lookback_days: 3  # Reduce to 3 days
```

**Test impact**:
```bash
# Test with reduced lookback
dbt run --selector evm_blocks_with_registry --vars '{"lookback_days": 3}'
```

### Step 4: Verify Improvement

```sql
-- Compare performance
SELECT
    DATE_TRUNC('day', start_time) as run_day,
    AVG(execution_time / 1000) as avg_seconds,
    AVG(bytes_scanned / 1024 / 1024 / 1024) as avg_gb
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE query_text ILIKE '%fact_evm_blocks%'
  AND query_text ILIKE '%MERGE%'
  AND start_time >= DATEADD(day, -14, CURRENT_TIMESTAMP)
GROUP BY 1
ORDER BY 1 DESC;
```

---

**Related**: See [README.md](./README.md) for full architecture and [TROUBLESHOOTING.md](./TROUBLESHOOTING.md) for common issues.
