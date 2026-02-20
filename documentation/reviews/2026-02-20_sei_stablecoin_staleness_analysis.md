# Sei Stablecoin Pipeline Staleness Analysis

**Date:** 2026-02-20
**Failing Job:** `daily_standard_8d737a18_job` (cron: `30 12 * * *` UTC)
**Owner:** Chris Rogers
**Sei Pipeline Owner:** Patrick Kim

> **Note:** Full refreshes of Sei tables are scheduled for this morning (Feb 20), which may resolve the immediate staleness.

---

## 1. Error Summary

Two `latest_day_complete` freshness tests failed in the `daily_standard_8d737a18_job` run, each returning 3 results (expected 0):

| Test | Table | Failing Pairs |
|------|-------|---------------|
| `latest_day_complete` | `agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18_silver` | sei/USDC, sei/USDT, sei/USDa |
| `latest_day_complete` | `agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver` | sei/USDC, sei/USDT, sei/USDa |

These test failures caused the downstream non-silver aggregation models (steps 47 and 48) to be **SKIPPED**.

---

## 2. What the Tests Check

The `latest_day_complete` macro (`macros/tests/generic/latest_day_complete.sql`) verifies that every `(CHAIN_NAME, ASSET_SYMBOL)` pair present in the last 14 days also has data on the **max date** across all chains. If a chain falls behind, its pairs appear in the 14-day window but are absent from the latest day.

**Compiled logic (simplified):**

```sql
-- All (chain, asset) pairs with data in the last 14 days
WITH all_pairs AS (
  SELECT CHAIN_NAME, ASSET_SYMBOL
  FROM agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18_silver
  WHERE DATE_DAY >= DATEADD(day, -14, CURRENT_DATE())
    AND <exclusion_filters>
  GROUP BY CHAIN_NAME, ASSET_SYMBOL
),
-- Pairs present on the latest day
latest_pairs AS (
  SELECT CHAIN_NAME, ASSET_SYMBOL
  FROM agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18_silver
  WHERE DATE_DAY = (SELECT MAX(DATE_DAY) FROM <filtered_data>)
    AND <exclusion_filters>
  GROUP BY CHAIN_NAME, ASSET_SYMBOL
)
-- Pairs in the window but missing from latest day = failures
SELECT * FROM all_pairs EXCEPT SELECT * FROM latest_pairs;
```

---

## 3. Traceback: Where the Data Stops

### 3a. Aggregation Layer (where the test runs)

```sql
SELECT CHAIN_NAME, MAX(DATE_DAY) as max_date, COUNT(DISTINCT DATE_DAY) as days_in_window
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_SYMBOL_CHAIN_STANDARD_8D737A18_SILVER
WHERE DATE_DAY >= DATEADD(day, -14, CURRENT_DATE())
GROUP BY CHAIN_NAME
ORDER BY max_date ASC
LIMIT 30;
```

**Result:** Sei's max date is **Feb 15**. All other 24 chains have data through **Feb 19**.

| CHAIN_NAME | MAX_DATE | DAYS_IN_WINDOW |
|------------|----------|----------------|
| **sei** | **2026-02-15** | **10** |
| aptos | 2026-02-19 | 14 |
| arbitrum | 2026-02-19 | 14 |
| ethereum | 2026-02-19 | 14 |
| ... (22 more) | 2026-02-19 | 14 |

### 3b. Sei Transfer/Event Pipeline

```sql
SELECT 'fact_sei_events' as model, max(block_timestamp)::date as max_date FROM PC_DBT_DB.PROD.FACT_SEI_EVENTS
UNION ALL
SELECT 'fact_sei_decoded_events', max(block_timestamp)::date FROM PC_DBT_DB.PROD.FACT_SEI_DECODED_EVENTS
UNION ALL
SELECT 'fact_sei_evm_token_transfers', max(block_timestamp)::date FROM PC_DBT_DB.PROD.FACT_SEI_EVM_TOKEN_TRANSFERS
UNION ALL
SELECT 'fact_sei_stablecoin_transfers', max(date) FROM PC_DBT_DB.PROD.FACT_SEI_STABLECOIN_TRANSFERS
UNION ALL
SELECT 'fact_sei_stablecoin_balances', max(date) FROM PC_DBT_DB.PROD.FACT_SEI_STABLECOIN_BALANCES;
```

| Model | Max Date |
|-------|----------|
| `fact_sei_events` | **2026-02-09** |
| `fact_sei_decoded_events` | 2026-02-09 |
| `fact_sei_evm_token_transfers` | 2026-02-09 |
| `fact_sei_stablecoin_transfers` | 2026-02-09 |
| `fact_sei_stablecoin_balances` | 2026-02-15 |

The entire Sei event pipeline is frozen at **Feb 9**. The balance model reaches Feb 15 because it computes running supply from cumulative transfers, not daily events.

### 3c. Table Alteration Timestamps

```sql
SELECT table_name, last_altered
FROM PC_DBT_DB.INFORMATION_SCHEMA.TABLES
WHERE table_schema = 'PROD' AND table_name IN (
  'FACT_SEI_EVENTS', 'FACT_SEI_DECODED_EVENTS',
  'FACT_SEI_EVM_TOKEN_TRANSFERS', 'FACT_SEI_STABLECOIN_TRANSFERS'
);
```

| Table | Last Altered |
|-------|-------------|
| `FACT_SEI_EVENTS` | 2026-02-15 20:24:19 PST |
| `FACT_SEI_DECODED_EVENTS` | 2026-02-15 20:24:19 PST |
| `FACT_SEI_EVM_TOKEN_TRANSFERS` | 2026-02-15 20:25:01 PST |
| `FACT_SEI_STABLECOIN_TRANSFERS` | 2026-02-15 20:25:46 PST |

All tables were last touched on **Feb 15** — the `daily_sei_job` ran that evening but found no new data to insert. The job has **not run since Feb 15** (5 days).

---

## 4. Root Cause: Dune Source Data Gap

### 4a. The Smoking Gun

```sql
SELECT block_time::date as dt, COUNT(*) as row_count
FROM ZKSYNC_DUNE.SEI.LOGS
WHERE block_time >= '2026-02-05'
GROUP BY dt
ORDER BY dt ASC;
```

| Date | Row Count |
|------|-----------|
| 2026-02-05 | 4,709,137 |
| 2026-02-06 | 3,791,019 |
| 2026-02-07 | 3,362,476 |
| 2026-02-08 | 2,290,507 |
| **2026-02-09 through 2026-02-16** | **NO DATA** |
| 2026-02-17 | 1,291,165 |
| 2026-02-18 | 4,551,176 |
| 2026-02-19 | 3,692,678 |
| 2026-02-20 | 935,287 |

**Dune stopped delivering Sei event logs after Feb 8, creating a complete 8-day gap (Feb 9-16). Data resumed on Feb 17.**

### 4b. Why `fact_sei_events` Shows Feb 9

The `clean_dune_evm_events` macro converts Dune's `block_time` from PST to UTC:

```sql
-- macros/dune/clean_dune_events.sql
CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', block_time) as block_timestamp
```

Late Feb 8 PST events become early Feb 9 UTC, which is why the model shows a max of Feb 9 despite the source's last full day being Feb 8.

### 4c. Why the Model Couldn't Self-Heal

The `fact_sei_events` incremental filter looks back 3 days:

```sql
WHERE block_timestamp >= (SELECT dateadd('day', -3, max(block_timestamp)) FROM {{ this }})
-- Resolves to: WHERE block_timestamp >= '2026-02-06 06:00:07'
```

When the model ran on Feb 15, it scanned the source for data from Feb 6 onwards. The source had no new data past Feb 8. The model found only rows it already had (deduped by `unique_key=["transaction_hash", "event_index"]`), resulting in 0 new inserts. This is technically a successful run — just with nothing to add.

### 4d. Why the Model Would Self-Heal Now

The 3-day lookback window (`>= Feb 6`) is wide enough to include Feb 17+ data:

```sql
-- Simulated: rows available past the current max that an incremental run would pick up
SELECT COUNT(*) as rows_available
FROM ZKSYNC_DUNE.SEI.LOGS
WHERE CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', block_time)
    >= DATEADD('day', -3, '2026-02-09 06:00:07')
  AND CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', block_time)
    > '2026-02-09 06:00:07';
-- Result: 10,470,306 rows available
```

An incremental run today would successfully ingest Feb 17-20 data. However, the **Feb 9-16 gap will persist** in the target table because Dune never delivered that data.

---

## 5. Why the `daily_sei_job` Stopped Running

The `daily_sei_job` is scheduled at `0 4 * * *` UTC (`chain_jobs.py:181`). All core Sei tables show `last_altered = Feb 15`. The job has not executed successfully in 5 days.

The x402 and Stargate Sei tables (different jobs) were updated as recently as Feb 19, confirming that the issue is specific to the `daily_sei_job`, not a general Snowflake or Dagster infrastructure problem.

This requires checking Dagster run history for `daily_sei_job` failures between Feb 16-20.

---

## 6. Data Flow Diagram

```
ZKSYNC_DUNE.SEI.LOGS                  (Fresh: Feb 20, GAP: Feb 9-16)
    │
    ▼
fact_sei_events                        (Stale: Feb 9, last_altered: Feb 15)
    │  macro: clean_dune_evm_events('sei')
    │  incremental: 3-day lookback from max(block_timestamp)
    ▼
fact_sei_decoded_events                (Stale: Feb 9)
    │  macro: decode_artemis_events('sei')
    ▼
fact_sei_evm_token_transfers           (Stale: Feb 9)
    │  macro: token_transfer_events('sei')
    ▼
fact_sei_token_transfers               (Stale: Feb 9)
    │
    ├──▶ fact_sei_stablecoin_transfers (Stale: Feb 9)
    │       macro: agg_chain_stablecoin_transfers('sei')
    │       joins: fact_sei_stablecoin_contracts (USDC x2, USDT, USDa)
    │
    ├──▶ fact_sei_stablecoin_balances  (Stale: Feb 15, cumulative supply)
    │
    ▼
ez_sei_stablecoin_metrics_by_address_with_labels
    │
    ▼
agg_daily_stablecoin_breakdown_with_labels_silver   (UNIONs all 25 chains)
    │
    ├──▶ agg_daily_stablecoin_breakdown_symbol_chain_..._silver   ◄── TEST FAILS
    │       └──▶ agg_daily_stablecoin_breakdown_symbol_chain_...  ◄── SKIPPED
    │
    └──▶ agg_daily_stablecoin_breakdown_bridge_supply_..._silver  ◄── TEST FAILS
            └──▶ agg_daily_stablecoin_breakdown_bridge_supply_... ◄── SKIPPED
```

---

## 7. Impact

- **2 tests failing** in `daily_standard_8d737a18_job`
- **2 downstream models SKIPPED** (`agg_daily_stablecoin_breakdown_symbol_chain` and `agg_daily_stablecoin_breakdown_bridge_supply` non-silver versions)
- Sei stablecoin supply data stale by **5 days** at the aggregation layer
- Sei event/transfer data stale by **11 days** at the pipeline layer
- All other 24 chains unaffected

---

## 8. Potential Interventions

### A. Immediate: Re-run the Sei Pipeline (Incremental)

Trigger the `daily_sei_job` manually in Dagster. An incremental run will:
- Pick up Feb 17-20 data from Dune (10.4M rows available)
- Leave the Feb 9-16 gap (Dune doesn't have this data)
- Unblock the downstream stablecoin freshness tests

```bash
# After the Sei pipeline runs, verify:
dbt run -s fact_sei_events fact_sei_decoded_events fact_sei_evm_token_transfers fact_sei_stablecoin_transfers
```

### B. Full Refresh (Recommended if Running Refreshes Today)

A full refresh of the Sei pipeline will:
- Rescan the complete Dune source
- Correctly reflect the Feb 9-16 gap
- Pick up all data from Feb 17 onwards
- Reset the incremental watermark to the true latest timestamp

```bash
dbt run -s fact_sei_events --full-refresh
dbt run -s +fact_sei_stablecoin_transfers --full-refresh
```

### C. Investigate `daily_sei_job` Dagster Failures

Check why the job hasn't run since Feb 15:
- Dagster UI: filter runs by `daily_sei_job`, date range Feb 15-20
- Look for timeout errors, Snowflake connection failures, or schedule disablement
- Job config: `artemis_dagster/jobs/primary_jobs/chain_jobs.py:175-185`

### D. Backfill the Dune Source Gap (Feb 9-16)

If the Feb 9-16 gap affects downstream analytics:
- Check with Dune if the data can be backfilled
- If not, document the gap as a known data quality issue for Sei
- The stablecoin balance model (cumulative) partially masks this since it carried forward supply through Feb 15

### E. No Code Changes to Tests

The existing test exclusion pattern (`CHAIN_NAME != 'solana'`, `ASSET_SYMBOL != 'USYC'`, etc.) should not be extended for Sei. This is a transient pipeline issue, not a permanent data characteristic. Once the Sei pipeline runs, the tests will pass naturally.

---

## 9. Verification Queries (Post-Fix)

After the pipeline is restored, run these to confirm resolution:

```sql
-- 1. Confirm fact_sei_events is fresh
SELECT MAX(block_timestamp)::date as max_date
FROM PC_DBT_DB.PROD.FACT_SEI_EVENTS;
-- Expected: >= 2026-02-19

-- 2. Confirm aggregation includes Sei on latest day
SELECT CHAIN_NAME, ASSET_SYMBOL, MAX(DATE_DAY) as max_date
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_SYMBOL_CHAIN_STANDARD_8D737A18_SILVER
WHERE CHAIN_NAME = 'sei'
GROUP BY CHAIN_NAME, ASSET_SYMBOL;
-- Expected: all 3 pairs (USDC, USDT, USDa) at >= 2026-02-19

-- 3. Confirm the Dune gap is reflected (no data for Feb 9-16)
SELECT block_timestamp::date as dt, COUNT(*) as row_count
FROM PC_DBT_DB.PROD.FACT_SEI_EVENTS
WHERE block_timestamp >= '2026-02-07'
GROUP BY dt
ORDER BY dt ASC;
-- Expected: data for Feb 7-9, gap for Feb 10-16, data from Feb 17+

-- 4. Re-run the failing tests manually
-- (from ~/dbt/)
-- dbt test -s agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18_silver
-- dbt test -s agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver
```
