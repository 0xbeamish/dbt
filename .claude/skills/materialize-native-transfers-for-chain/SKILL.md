---
name: materialize-native-transfers-for-chain
description: Use when running fact_evm_native_transfers for a newly configured chain — runs the model with only_run_chains, pulls query chain from Snowflake, analyzes source distribution, writes enablement report.
---

# Materialize Native Transfers for Chain

Run `fact_evm_native_transfers` for a chain after it has been configured via `/configure-native-transfers-for-chain`.

**After this skill completes, run:** `/validate-native-transfers-for-chain <chain>` for data quality + P2P validation.

**Snowflake connection:** Use `snow sql -c artemis` for queries.

---

## Phase 1: Decide Run Strategy

### First run for this chain (no prior rows in CORE.EVM.NATIVE_TRANSFERS for this chain)

A fresh chain has nothing to delete. The normal 3-day lookback would only insert the last 3 days. To seed full history, you have two options:

**Option A (preferred):** Use `fully_backfill_chains` to force full history via the CTE filter, without tripping the full-refresh protection:

```bash
cd ~/dbt/nextgen_dbt && source syncenv
dbt run -s fact_evm_native_transfers \
  --vars '{"only_run_chains": ["{chain}"], "fully_backfill_chains": ["{chain}"]}' \
  --threads 1
```

This is the same pattern token_transfers and address_balances use for new-chain bootstrap. The delete+insert DELETE scans zero rows for the chain (correct — nothing to delete), and the INSERT lands full history.

**Option B (only if rebuilding ethereum or reshaping the whole table):** Full refresh with the unlock var — drops and recreates the table:

```bash
dbt run -s fact_evm_native_transfers --full-refresh \
  --vars '{"only_run_chains": ["{chain}"], "allow_full_refresh_evm_native_transfers": true}'
```

This drops the base table and rebuilds ALL chains in the gate — use with care. Only relevant if reshaping schema.

### Chain already has rows (re-run / incremental)

Run without backfill vars for a normal 3-day incremental:

```bash
dbt run -s fact_evm_native_transfers --vars '{"only_run_chains": ["{chain}"]}' --threads 1
```

---

## Phase 2: Run and Capture Output

Record `start_time` and `end_time` (wall clock). Capture the full dbt output. Note:
- Row counts (`rows_affected`)
- Wall time
- Warehouse used (model auto-selects `NEXTGEN_EVM_2XL` for full refresh, `NEXTGEN_EVM_MEDIUM` for incremental)
- Any errors or warnings

**Common issues:**
- `no matching rows in chain_metadata` — chain's `is_current = true` row missing from `gold_chains_metadata`. Investigate chain seed.
- Timeout / credits blowout — override warehouse: `--vars '{"override_warehouse": "NEXTGEN_EVM_3XL"}'`
- `amount_usd` all 0 — pricing dim has no coverage for `gas_token_coingecko_id`. Check Phase 1d of configure skill.

---

## Phase 3: Query Chain Analysis

Pull the query chain from Snowflake. The model creates one `__dbt_tmp` staging table, one DELETE, one INSERT.

```sql
SELECT query_id,
       LEFT(query_text, 400) AS preview,
       execution_status,
       ROUND(total_elapsed_time/1000, 1) AS secs,
       rows_produced, rows_deleted, rows_inserted,
       ROUND(bytes_scanned / (1024*1024*1024), 1) AS gb_scanned,
       warehouse_name,
       start_time
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE user_name = '{snowflake_user}'
  AND start_time >= '{run_start_time}'::TIMESTAMP_LTZ
  AND start_time <= '{run_end_time}'::TIMESTAMP_LTZ
  AND (query_text ILIKE '%native_transfers%' OR query_text ILIKE '%NEXTGEN_EVM%')
  AND LENGTH(query_text) > 50
ORDER BY start_time ASC
LIMIT 30;
```

**Classify each query:**

| Phase | Pattern | Expected |
|-------|---------|----------|
| Pre-hook warehouse | `USE WAREHOUSE NEXTGEN_EVM_*` | <1s |
| CTAS staging | `create or replace temporary table ... native_transfers__dbt_tmp` | **Main cost** |
| DELETE | `delete from ... native_transfers ... where ...` | Seconds to minutes |
| INSERT | `insert into ... native_transfers` | Seconds to minutes |
| Post-hook clustering | `ALTER TABLE ... CLUSTER BY` | <1s |

**Flag anomalies:**
- CTAS scanned >> expected (check chain filter is actually in compiled SQL)
- DELETE affected rows on a fresh chain (should be 0 on first bootstrap — unique_key constrains to chain's partitions only)
- FAILED_WITH_ERROR queries

---

## Phase 4: Quick Smoke Check

Before the full validate skill runs, confirm rows landed and look sane:

```sql
SELECT COUNT(*) AS n,
       MIN(block_date) AS min_d,
       MAX(block_date) AS max_d,
       COUNT(DISTINCT native_transfer_source) AS source_types
FROM CORE.EVM.NATIVE_TRANSFERS
WHERE chain = '{chain}' LIMIT 1;
```

Expected:
- `n` > 0
- `source_types` = 2 (trace+gas_fee OR tx_value+gas_fee — never 3 because trace-enabled chains exclude tx_value and vice versa)
- `max_d` ≈ CURRENT_DATE - 1 (pricing join excludes today)

---

## Phase 5: Enablement Report

Write to `nextgen_dbt/documentation/native_transfers_rollout/{chain}_enablement.md`.

```markdown
# Native Transfers Enablement: {chain}

**Date:** YYYY-MM-DD
**Operator:** Claude Code

## Preflight

| Metric | Value |
|--------|-------|
| Source path | trace+gas_fee / tx_value+gas_fee |
| Transactions upstream | {N} rows ({earliest} to {latest}) |
| Traces upstream (if trace-enabled) | {N} rows |
| Pricing coverage | {earliest_price} to {latest_price} |

## Run Results

| Metric | Value |
|--------|-------|
| Strategy | fully_backfill_chains / incremental |
| Warehouse | NEXTGEN_EVM_* |
| Wall time | |
| Rows inserted | |
| CTAS time | |
| CTAS GB scanned | |
| DELETE time | |
| INSERT time | |

## Smoke Check

| Metric | Value |
|--------|-------|
| Row count (chain) | |
| Date range | |
| Source types | 2 (trace+gas_fee / tx_value+gas_fee) |
| Max block_date | |

## Next Steps

- [ ] Run `/validate-native-transfers-for-chain {chain}`
- [ ] If validation passes, the chain is production-ready
```

---

## Phase 6: Update Rollout Overview (if exists)

If `nextgen_dbt/documentation/native_transfers_rollout/00_OVERVIEW.md` exists, add a row to the rollout status table. Keep it thin — one line per chain.

If it doesn't exist, note for the user that the first rollout enablement could seed this overview file. Don't create it eagerly.
