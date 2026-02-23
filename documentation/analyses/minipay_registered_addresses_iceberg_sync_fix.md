# Fix: `minipay_registered_addresses` Iceberg Sync

**Date:** 2026-02-23
**Priority:** Medium
**Status:** Not started
**Assigned to:** TBD
**Related:** `plasma_transfers_standard_data_gap_incident.md`, `tether_delivery_suite_testing_guide.md`

---

## Problem Summary

The `minipay_registered_addresses` table in Tether's Databricks Iceberg share is **frozen** — it was populated once when the Iceberg table was created (CTAS) and has never been synced since. Tether is seeing stale data with duplicates and missing accounts.

**Current state (as of 2026-02-23):**

| Metric | Snowflake (source of truth) | Iceberg (what Tether sees) |
|--------|---:|---:|
| Total rows | 13,639,702 | 13,889,360 |
| Distinct accounts | 13,613,739 | 13,099,039 |
| Latest `first_tx` | 2026-02-23 04:34:49 | **2026-02-05 04:29:55** |
| Accounts with duplicates | 17,651 | **216,484** |
| Total duplicate rows | 43,614 | **1,006,805** |

Iceberg has **249K extra rows** (stale duplicates), **514K fewer distinct accounts** (new registrations never synced), and its most recent data is from **Feb 5** — 18 days behind.

---

## Two Bugs (Fix Both)

### Bug 1: Iceberg Sync Never Fires (Critical)

**File:** `gokustats-back-end/artemis_dagster/extract_load/misc_sources/snowflake_to_databricks_share/snowflake_to_databricks_share.py`
**Lines:** 315-322

```python
DatabricksShareConfig(
    target_database="ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1",
    target_schema="tether",
    target_table="minipay_registered_addresses",
    join_keys=["account", "first_tx"],
    # Setting incremental_key to TO_TIMESTAMP_NTZ(0) so that we can do a full refresh every time
    incremental_key="TO_TIMESTAMP_NTZ(0)",
),
```

The comment says "full refresh every time" but the opposite happens. Here's why:

The sync job runs `generate_delete_insert_statement()` (lines 115-140), which produces:

```sql
-- Step 1: Compute cutoff (yesterday, or 7 days ago on Sunday)
SET merge_cutoff = (
    CASE
        WHEN DAYOFWEEK(CURRENT_DATE) = 0
        THEN DATEADD('DAY', -7, CURRENT_DATE)   -- e.g., 2026-02-16
        ELSE DATEADD('DAY', -1, CURRENT_DATE)    -- e.g., 2026-02-22
    END
);

-- Step 2: Delete recent Iceberg rows
DELETE FROM iceberg."tether"."minipay_registered_addresses"
WHERE TO_TIMESTAMP_NTZ(0) >= $merge_cutoff;
--    ^^^^^^^^^^^^^^^^^^
--    1970-01-01 00:00:00 >= 2026-02-22  →  FALSE  →  DELETES NOTHING

-- Step 3: Insert recent Snowflake rows
INSERT INTO iceberg."tether"."minipay_registered_addresses"
SELECT * FROM PC_DBT_DB.PROD.minipay_registered_addresses
WHERE TO_TIMESTAMP_NTZ(0) >= $merge_cutoff;
--    ^^^^^^^^^^^^^^^^^^
--    1970-01-01 00:00:00 >= 2026-02-22  →  FALSE  →  INSERTS NOTHING
```

`TO_TIMESTAMP_NTZ(0)` is a **constant** (epoch zero = 1970-01-01 00:00:00). It will never be >= any recent date. The DELETE deletes nothing, the INSERT inserts nothing. The table is frozen at whatever was in it when the CTAS first created it.

**This is confirmed in Snowflake query history** — the INSERT runs every 4 hours via `SERVICE_DAGSTER` and successfully returns 0 rows each time.

### Bug 2: dbt Model Creates Duplicates (Secondary)

**File:** `gokustats-back-end/artemis_dagster/dbt_transform/snowflake/models/projects/standard_8d737a18/minipay_registered_addresses.sql`

```sql
{{config(
  materialized="incremental",
  snowflake_warehouse="STANDARD_8D737A18",
  unique_key=["account", "first_tx"]   -- ← composite unique key
)}}

SELECT
  '0x' || substr(input, 163, 40) AS account,
  MIN(block_timestamp) AS first_tx
FROM {{ source("PROD", "fact_celo_traces") }}
WHERE
  lower(from_address) = '0xc245ed03ed53cf862a274a76dcd94549ce1e0401'
  AND substr(input, 1, 10) = '0xb71aae46'
  AND status = 1
  {% if is_incremental() %}
    AND block_timestamp >= (select dateadd('day', -7, max(first_tx)) from {{ this }})
  {% endif %}
GROUP BY 1
```

**The issue:** `unique_key=["account", "first_tx"]` treats `(account, first_tx)` as a composite key. This means:

- If an account re-registers (calls the contract again), the incremental window picks up a new `MIN(block_timestamp)` for that 7-day window
- Since the new `(account, new_first_tx)` pair doesn't match the existing `(account, old_first_tx)` pair, dbt MERGE inserts it as a new row instead of updating
- Result: same account appears multiple times with different `first_tx` values

**Proof:** Snowflake has 25,963 excess rows (13,639,702 total - 13,613,739 distinct accounts). Example:

```
account                                     | first_tx
0x961120132e77e3903a5fc200f3f977bd5e190132   | 2025-11-18 12:27:33
0x961120132e77e3903a5fc200f3f977bd5e190132   | 2026-02-13 05:50:51   ← duplicate
0x961120132e77e3903a5fc200f3f977bd5e190132   | 2026-02-14 06:20:44   ← duplicate
0x961120132e77e3903a5fc200f3f977bd5e190132   | 2026-02-15 16:27:30   ← duplicate
```

The table should have exactly 1 row per account with the **earliest** `first_tx`.

---

## How the dbt Model Works

The model reads from `fact_celo_traces` (Celo blockchain trace data) and extracts MiniPay wallet registrations:

1. **Source:** `PC_DBT_DB.PROD.FACT_CELO_TRACES` — all Celo trace-level data
2. **Filter:** Traces where `from_address` = `0xc245ed03ed53cf862a274a76dcd94549ce1e0401` (MiniPay factory contract) and `input` starts with `0xb71aae46` (specific function selector) and `status = 1` (successful)
3. **Extract:** The wallet address is parsed from the trace input data: `'0x' || substr(input, 163, 40)`
4. **Aggregate:** `MIN(block_timestamp)` gives the first registration time per account
5. **Incremental:** 7-day lookback from `MAX(first_tx)`, grouped by account

**The model runs in the closed-source Dagster dbt project** (`artemis_snowflake_closed_source`), NOT in the open-source `~/dbt` project. It runs on the `SMALL` warehouse via `SERVICE_DAGSTER`.

---

## Fix Plan

### Part 1: Fix the dbt Model (Bug 2)

**File to change:** `gokustats-back-end/artemis_dagster/dbt_transform/snowflake/models/projects/standard_8d737a18/minipay_registered_addresses.sql`

**Change the `unique_key` from composite to single:**

```sql
-- BEFORE:
{{config(materialized="incremental", snowflake_warehouse="STANDARD_8D737A18", unique_key=["account", "first_tx"])}}

-- AFTER:
{{config(materialized="incremental", snowflake_warehouse="STANDARD_8D737A18", unique_key="account")}}
```

With `unique_key="account"`, the dbt MERGE will match on `account` alone. When an incremental run finds an account that already exists, it will UPDATE the `first_tx` rather than inserting a new row. Since the SELECT uses `MIN(block_timestamp)`, the update will keep the earliest timestamp.

**After merging, run a full-refresh to deduplicate:**

```bash
cd ~/gokustats-back-end  # or wherever the closed-source dbt project is run from
dbt run -s minipay_registered_addresses --full-refresh
```

**Verification query (run after full-refresh):**

```sql
-- Should return 0 rows (no duplicates)
SELECT account, COUNT(*) AS cnt
FROM PC_DBT_DB.PROD.MINIPAY_REGISTERED_ADDRESSES
GROUP BY account
HAVING COUNT(*) > 1
LIMIT 10;

-- Should show total_rows = distinct_accounts
SELECT
  COUNT(*) AS total_rows,
  COUNT(DISTINCT account) AS distinct_accounts,
  COUNT(*) - COUNT(DISTINCT account) AS duplicates
FROM PC_DBT_DB.PROD.MINIPAY_REGISTERED_ADDRESSES;
```

### Part 2: Fix the Iceberg Sync (Bug 1)

**File to change:** `gokustats-back-end/artemis_dagster/extract_load/misc_sources/snowflake_to_databricks_share/snowflake_to_databricks_share.py`

**The problem:** This table has no date column that works as an incremental key. The `first_tx` column is the registration timestamp, and the DELETE+INSERT pattern would delete rows based on when accounts *registered*, not when they were *synced*. Using `first_tx` would miss updates to existing accounts.

**Recommended fix — change to `first_tx` as incremental key and accept the tradeoff:**

```python
# BEFORE (line 315-322):
DatabricksShareConfig(
    target_database="ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1",
    target_schema="tether",
    target_table="minipay_registered_addresses",
    join_keys=["account", "first_tx"],
    # Setting incremental_key to TO_TIMESTAMP_NTZ(0) so that we can do a full refresh every time
    incremental_key="TO_TIMESTAMP_NTZ(0)",
),

# AFTER:
DatabricksShareConfig(
    target_database="ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1",
    target_schema="tether",
    target_table="minipay_registered_addresses",
    join_keys=["account"],
    incremental_key="first_tx",
),
```

**Why this works after Bug 2 is fixed:**
- With `unique_key="account"` in the dbt model, each account has exactly 1 row in Snowflake
- `first_tx` = the earliest registration timestamp, which never changes once set correctly
- New accounts get `first_tx` = their first trace timestamp (always recent)
- The DELETE+INSERT with `first_tx >= merge_cutoff` will pick up new accounts from the last 1 day (or 7 on Sunday)
- `join_keys=["account"]` (not composite) matches the deduped table

**Important:** Bug 2 (dbt model fix + full-refresh) MUST be completed before Bug 1 is deployed, otherwise the Iceberg sync will inherit the duplicated Snowflake data.

### Part 3: One-Time Iceberg Data Repair

After both code changes are merged and the Snowflake full-refresh is done, the Iceberg table needs a one-time wipe and reload. The regular sync can't recover from 18 days of divergence.

**Option A — Manual SQL (requires Snowflake access with write to Iceberg catalog):**

```sql
-- Step 1: Wipe the Iceberg table
DELETE FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1."tether"."minipay_registered_addresses"
WHERE TRUE;

-- Step 2: Full reload from Snowflake
INSERT INTO ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1."tether"."minipay_registered_addresses"
SELECT * FROM PC_DBT_DB.PROD.MINIPAY_REGISTERED_ADDRESSES;
```

**Option B — Use the Dagster job with a temporary extended lookback:**

Temporarily change the `merge_cutoff` in `generate_delete_insert_statement` to reach far enough back:

```python
# Temporarily change DATEADD('DAY', -1, ...) to DATEADD('YEAR', -5, ...)
# This makes merge_cutoff = 2021, which is before any first_tx value
# The DELETE will wipe everything, the INSERT will reload everything
```

Then run:
```bash
dagster job execute -f artemis_dagster/misc_definitions.py -j snowflake_to_databricks_share_refresh_job
```

Then **revert the temporary change immediately**.

**Option B is preferred** because it uses the existing sync infrastructure and doesn't require direct SQL access to the Iceberg catalog. Coordinate with Alex Kan if needed.

**Verification query (run after Iceberg repair):**

```sql
-- Compare Snowflake vs Iceberg
SELECT
  'snowflake' AS source,
  COUNT(*) AS total_rows,
  COUNT(DISTINCT account) AS distinct_accounts,
  MAX(first_tx) AS latest_first_tx
FROM PC_DBT_DB.PROD.MINIPAY_REGISTERED_ADDRESSES

UNION ALL

SELECT
  'iceberg' AS source,
  COUNT(*) AS total_rows,
  COUNT(DISTINCT account) AS distinct_accounts,
  MAX(first_tx) AS latest_first_tx
FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1."tether"."minipay_registered_addresses";
```

**Expected result:** Both rows should show identical `total_rows`, `distinct_accounts`, and similar `latest_first_tx` (Snowflake may be slightly ahead if new accounts registered between the fix and the query).

---

## Execution Order

```
Step 1: Fix dbt model unique_key (PR in gokustats-back-end)
         ↓
Step 2: Merge PR, run: dbt run -s minipay_registered_addresses --full-refresh
         ↓
Step 3: Verify Snowflake is clean (0 duplicates, total = distinct)
         ↓
Step 4: Fix Iceberg sync config (PR in gokustats-back-end — can be same PR as Step 1)
         ↓
Step 5: Merge, then one-time Iceberg wipe+reload (Option A or B above)
         ↓
Step 6: Verify Snowflake ↔ Iceberg parity
         ↓
Step 7: Wait for next scheduled sync (4 hours), verify it works
```

Steps 1 and 4 can be in the same PR since they're both in `gokustats-back-end`. The full-refresh (Step 2) and Iceberg repair (Step 5) are runtime operations done after merging.

---

## Files to Change

| File | Change | Repo |
|------|--------|------|
| `artemis_dagster/dbt_transform/snowflake/models/projects/standard_8d737a18/minipay_registered_addresses.sql` | Change `unique_key=["account", "first_tx"]` to `unique_key="account"` | `gokustats-back-end` |
| `artemis_dagster/extract_load/misc_sources/snowflake_to_databricks_share/snowflake_to_databricks_share.py` (lines 315-322) | Change `incremental_key="TO_TIMESTAMP_NTZ(0)"` to `incremental_key="first_tx"`, change `join_keys=["account", "first_tx"]` to `join_keys=["account"]` | `gokustats-back-end` |

---

## Verification Queries (Complete Checklist)

Run these in order after each step to confirm success.

### After Step 2 (Snowflake full-refresh):

```sql
-- V1: No duplicates in Snowflake
SELECT account, COUNT(*) AS cnt
FROM PC_DBT_DB.PROD.MINIPAY_REGISTERED_ADDRESSES
GROUP BY account
HAVING COUNT(*) > 1
LIMIT 10;
-- Expected: 0 rows

-- V2: Row count = distinct count
SELECT
  COUNT(*) AS total_rows,
  COUNT(DISTINCT account) AS distinct_accounts
FROM PC_DBT_DB.PROD.MINIPAY_REGISTERED_ADDRESSES;
-- Expected: total_rows = distinct_accounts (should be ~13.6M)

-- V3: Data range is sensible
SELECT
  MIN(first_tx) AS earliest,
  MAX(first_tx) AS latest,
  COUNT(*) AS total
FROM PC_DBT_DB.PROD.MINIPAY_REGISTERED_ADDRESSES;
-- Expected: earliest ~2023-08-29, latest ~today, total ~13.6M
```

### After Step 5 (Iceberg repair):

```sql
-- V4: Snowflake ↔ Iceberg parity
SELECT
  'snowflake' AS source,
  COUNT(*) AS total_rows,
  COUNT(DISTINCT account) AS distinct_accounts,
  MAX(first_tx) AS latest_first_tx
FROM PC_DBT_DB.PROD.MINIPAY_REGISTERED_ADDRESSES
UNION ALL
SELECT
  'iceberg' AS source,
  COUNT(*) AS total_rows,
  COUNT(DISTINCT account) AS distinct_accounts,
  MAX(first_tx) AS latest_first_tx
FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1."tether"."minipay_registered_addresses";
-- Expected: both rows identical (or Snowflake slightly ahead)

-- V5: No duplicates in Iceberg
SELECT account, COUNT(*) AS cnt
FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1."tether"."minipay_registered_addresses"
GROUP BY account
HAVING COUNT(*) > 1
LIMIT 10;
-- Expected: 0 rows
```

### After Step 7 (next scheduled sync):

```sql
-- V6: Re-run V4 to confirm sync is working
-- Also check: did the sync job add new accounts?
SELECT
  MAX(first_tx) AS latest_first_tx
FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1."tether"."minipay_registered_addresses";
-- Expected: within a few hours of CURRENT_TIMESTAMP (accounts register continuously)
```

---

## Context for Reviewers

- **What is MiniPay?** A mobile wallet on the Celo blockchain. The `minipay_registered_addresses` table tracks every wallet that has ever registered with the MiniPay factory contract (`0xc245ed03ed53cf862a274a76dcd94549ce1e0401`).
- **Who uses this data?** Tether accesses it via their Databricks Iceberg share. It's one of 16 tables in the Tether delivery suite.
- **Why does Tether care?** MiniPay is a major USDT distribution channel on Celo. Registered address counts are a key growth metric.
- **Risk of this fix:** Low. The table is small (~14M rows, ~394 MB), the fix is straightforward (unique key + incremental key), and the full-refresh + Iceberg reload are well-understood operations used successfully for the Plasma incident on Feb 23.
- **The original code comment was misleading:** Line 321 says `# Setting incremental_key to TO_TIMESTAMP_NTZ(0) so that we can do a full refresh every time` — the author intended a full refresh, but the DELETE+INSERT pattern requires the incremental key to be >= the cutoff date. A constant from 1970 will never satisfy that condition. The fix addresses the *intent* of the original code.

---

*Created 2026-02-23. See `tether_delivery_suite_testing_guide.md` for the broader testing plan and `plasma_transfers_standard_data_gap_incident.md` for the related Plasma incident.*
