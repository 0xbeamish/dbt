---
name: enable-address-balances-for-chain
description: Enable a chain for address_balances — expands the gate macro, runs both strategy variants with --threads 1, analyzes Snowflake query chains, compares merge vs delete+insert performance
argument-hint: "<chain_name> (e.g., plasma, codex, ink, ethereum)"
---

# Enable Address Balances for Chain

Operationalizes the chain-by-chain rollout of `fact_evm_address_balances`. Expands the gate macro, runs both strategy variants, monitors execution via Snowflake query history, and compares results.

**After this skill completes, run:** `/validate-address-balances-for-chain <chain>` for data quality validation.

**Snowflake connection:** Use `snowsql -c dbt -w NEXTGEN_EVM_SMALL` for queries. Use `-w NEXTGEN_EVM_MEDIUM` for chains with > 1B transfers.

---

## Phase 1: Preflight

### 1a. Read current gate

Read `nextgen_dbt/macros/config/evm_chains_config.sql` and find the `address_balances_enabled_chains()` macro. List currently enabled chains.

### 1b. Validate chain exists and has data

```sql
-- Check chain is in evm_chains_config with events enabled
-- (read the macro file — no query needed)

-- Verify chain has data in token_transfers
SELECT COUNT(*) as transfer_count,
       MIN(block_date) as earliest,
       MAX(block_date) as latest,
       COUNT(DISTINCT block_date) as active_dates
FROM GOLD.EVM.TOKEN_TRANSFERS
WHERE chain = '{chain}'
LIMIT 1;
```

If 0 rows: STOP. Chain needs token_transfers data first.

### 1c. Estimate size

```sql
-- Position count and transfer volume
SELECT
    COUNT(*) as transfers,
    APPROX_COUNT_DISTINCT(from_address || '|' || contract_address) as approx_from_positions,
    APPROX_COUNT_DISTINCT(to_address || '|' || contract_address) as approx_to_positions,
    DATEDIFF(day, MIN(block_date), MAX(block_date)) as date_span_days
FROM GOLD.EVM.TOKEN_TRANSFERS
WHERE chain = '{chain}';
```

### 1d. Check if already enabled

If chain is already in the gate, inform the user and ask if they want to re-run (incremental) or skip to validation.

### 1e. Display preflight report

```
=== Preflight: {chain} ===
Token transfers: {N} rows ({earliest} to {latest}, {days} days)
Estimated positions: ~{N} (from) + ~{N} (to)
Currently enabled chains: {list}
Status: Ready to enable / Already enabled / No data
```

Wait for user confirmation before proceeding.

---

## Phase 2: Expand Gate

Edit `nextgen_dbt/macros/config/evm_chains_config.sql`:

Find the `address_balances_enabled_chains()` macro and add the chain to the return list. Maintain alphabetical order within the list.

```python
# Before:
{% macro address_balances_enabled_chains() %}
  {{ return(['tempo']) }}
{% endmacro %}

# After (adding plasma):
{% macro address_balances_enabled_chains() %}
  {{ return(['plasma', 'tempo']) }}
{% endmacro %}
```

Show git diff to the user for confirmation.

---

## Phase 3: Run Both Models

Run with `--threads 1` for clean query chain analysis (sequential execution, no interleaved queries):

```bash
cd ~/dbt/nextgen_dbt && source syncenv && dbt run -s fact_evm_address_balances fact_evm_address_balances_merge --threads 1
```

**Expected behavior for a new chain:**
- Detection summary shows: `NEW CHAINS (auto-detected): {chain}`
- The chain is auto-added to `fully_backfill_chains` (full history processed)
- First model completes, then second starts (--threads 1)

Capture the full dbt output. Note:
- Row counts for each model
- Timing for each model
- Any errors or warnings
- Detection summary (new chains detected, backfill targets)

**If a model fails:** Check the error message. Common issues:
- `Object '_ab_backfill_targets' does not exist` — bridge table session issue (merge variant needs `tmp_relation_type="table"`)
- `ambiguous column name` — missing table alias in a filter macro
- Timeout — chain too large for the default warehouse, use `--vars '{"override_warehouse": "NEXTGEN_EVM_2XL"}'`

---

## Phase 4: Query Chain Analysis

After the run completes, pull the query chain from Snowflake. The dbt output shows timing, but the query chain reveals the full execution detail.

```sql
-- Find all queries from the run (adjust time window to match run start)
SELECT query_id,
       LEFT(query_text, 400) as preview,
       execution_status,
       ROUND(total_elapsed_time/1000, 1) as secs,
       rows_produced, rows_deleted, rows_inserted,
       ROUND(bytes_scanned / (1024*1024*1024), 1) as gb_scanned,
       warehouse_name,
       start_time
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE user_name = '{snowflake_user}'
  AND start_time >= '{run_start_time}'::TIMESTAMP_LTZ
  AND start_time <= '{run_end_time}'::TIMESTAMP_LTZ
  AND query_text NOT ILIKE '%show objects%'
  AND query_text NOT ILIKE '%show terse%'
  AND query_text NOT ILIKE '%DESCRIBE%'
  AND query_text NOT ILIKE '%ACCOUNT_USAGE%'
  AND LENGTH(query_text) > 50
ORDER BY start_time ASC
LIMIT 50;
```

**Classify each query into phases:**

| Phase | Identifying Pattern | Expected |
|-------|-------------------|----------|
| Detection warehouse | `USE WAREHOUSE NEXTGEN_EVM` | < 1s |
| New chain detection (existing) | `SELECT DISTINCT chain FROM ... address_balances` | < 1s (tempo-only table) |
| New chain detection (source) | `SELECT DISTINCT chain FROM ... token_transfers` | 1-5s |
| Bridge table creation | `CREATE OR REPLACE TEMPORARY TABLE _ab_` | < 1s |
| Pre-hook warehouse | `USE WAREHOUSE NEXTGEN_EVM` | < 1s |
| **CTAS staging** | `create or replace temporary table ... address_balances__dbt_tmp` | **Main cost** — varies by chain size |
| BEGIN | `BEGIN` | < 1s |
| DELETE (delete+insert) | `delete from ... address_balances` | Seconds to minutes |
| MERGE (merge variant) | `merge into ... address_balances_merge` | Seconds to minutes |
| INSERT | `insert into ... address_balances` | Seconds to minutes |
| COMMIT | `COMMIT` | < 1s |
| Post-hook clustering | `ALTER TABLE ... CLUSTER BY` | < 1s |

**For each model, report:**
- CTAS timing, rows produced, GB scanned
- DELETE/MERGE timing, rows affected
- INSERT timing, rows inserted
- Total wall time
- Any failed queries

**Flag anomalies:**
- CTAS scanned >> expected (check CTE filter, may not be pruning to the chain correctly)
- DELETE/MERGE affected 0 rows on a new chain (expected for first run — the table was just created)
- Any FAILED_WITH_ERROR queries

---

## Phase 5: Strategy Comparison

### 5a. Row count parity

```sql
SELECT 'delete+insert' as strategy, COUNT(*) as row_count
FROM GOLD.EVM.ADDRESS_BALANCES WHERE chain = '{chain}'
UNION ALL
SELECT 'merge', COUNT(*)
FROM GOLD.EVM.ADDRESS_BALANCES_MERGE WHERE chain = '{chain}';
```

### 5b. Data parity (full comparison)

```sql
SELECT COUNT(*) as total_rows,
       SUM(CASE WHEN a.balance_raw != b.balance_raw THEN 1 ELSE 0 END) as balance_mismatches,
       SUM(CASE WHEN a.daily_net_flow_raw != b.daily_net_flow_raw THEN 1 ELSE 0 END) as flow_mismatches
FROM GOLD.EVM.ADDRESS_BALANCES a
FULL OUTER JOIN GOLD.EVM.ADDRESS_BALANCES_MERGE b
    ON a.artemis_chain_id = b.artemis_chain_id
    AND a.block_date = b.block_date
    AND a.address = b.address
    AND a.contract_address = b.contract_address
WHERE a.chain = '{chain}' OR b.chain = '{chain}';
```

### 5c. Performance comparison

From the query chain analysis in Phase 4, extract timing for each model:

| Metric | delete+insert | merge |
|--------|---------------|-------|
| CTAS staging time | | |
| CTAS rows produced | | |
| CTAS GB scanned | | |
| DELETE/MERGE time | | |
| DELETE/MERGE rows affected | | |
| INSERT time | | |
| INSERT rows | | |
| **Total wall time** | | |

Note: On the first run (full refresh), both strategies behave identically (pure INSERT). The real comparison happens on **incremental runs** (second run onward).

### 5d. Run incremental to compare strategies

If this was the first run, trigger a second run to test incremental behavior:

```bash
dbt run -s fact_evm_address_balances fact_evm_address_balances_merge --threads 1
```

Then repeat the query chain analysis and performance comparison for the incremental run.

---

## Phase 6: Enablement Report

Write the report to `nextgen_dbt/documentation/address_balances_rollout/{chain}_enablement.md`.

**Report template:**

```markdown
# Address Balances Enablement: {chain}

**Date:** YYYY-MM-DD
**Operator:** Claude Code

## Preflight

| Metric | Value |
|--------|-------|
| Token transfers | {N} rows |
| Date range | {earliest} to {latest} ({days} days) |
| Estimated positions | ~{N} |

## Run Results

### Full Refresh (first run)

| Metric | delete+insert | merge |
|--------|---------------|-------|
| Rows | | |
| Wall time | | |
| CTAS time | | |
| CTAS GB scanned | | |

### Incremental (second run)

| Metric | delete+insert | merge |
|--------|---------------|-------|
| Rows | | |
| Wall time | | |
| CTAS time | | |
| DELETE/MERGE time | | |
| INSERT time | | |

## Data Parity

- Row count match: YES / NO
- Balance mismatches: 0 / N
- Flow mismatches: 0 / N

## Strategy Recommendation

Based on this chain's performance:
- [ ] delete+insert is faster
- [ ] merge is faster
- [ ] No meaningful difference

## Query Chain

### delete+insert
| Phase | Query ID | Duration | Rows | GB Scanned |
|-------|----------|----------|------|------------|
| ... | | | | |

### merge
| Phase | Query ID | Duration | Rows | GB Scanned |
|-------|----------|----------|------|------------|
| ... | | | | |

## Next Steps

- [ ] Run `/validate-address-balances-for-chain {chain}`
- [ ] If validation passes, the chain is production-ready
```

---

## Phase 7: Update Rollout Overview

Read `nextgen_dbt/documentation/address_balances_rollout/00_OVERVIEW.md` and update:

1. **Rollout Status table** — add a row for the new chain with date, row count, links to enablement/validation docs, and strategy notes
2. **Strategy Comparison Summary** — update if this chain provides data at a new scale tier
3. **Seed Gaps Found** — add any gaps discovered during preflight or validation
4. **"Not yet enabled" list** — remove the chain from the list

Keep the overview thin — one line per chain in the table, not paragraphs.
