# Fix: `minipay_registered_addresses` Iceberg Sync

**Date:** 2026-02-23 (updated 2026-02-25)
**Priority:** Medium
**Status:** In progress — [dbt#3172](https://github.com/anthropics/dbt/pull/3172) (SQL model fix), [gokustats#5138](https://github.com/anthropics/gokustats-back-end/pull/5138) (Iceberg sync fix)
**Assigned to:** Chris
**Related:** `plasma_transfers_standard_data_gap_incident.md`, `tether_delivery_suite_testing_guide.md`

---

## Problem Summary

The `minipay_registered_addresses` table in Tether's Databricks Iceberg share is **frozen** — it was populated once when the Iceberg table was created (CTAS) and has never been synced since. Tether is seeing stale data with duplicates and missing accounts.

**Current state (as of 2026-02-25):**

| Metric | Snowflake (source of truth) | Iceberg (what Tether sees) |
|--------|---:|---:|
| Total rows | 13,766,026 | 13,889,360 |
| Distinct accounts | 13,728,476 | 13,099,039 |
| Latest `first_tx` | 2026-02-25 | **2026-02-05 04:29:55** |
| Accounts with duplicates | 21,082 | **216,484** |
| Total duplicate rows | 37,550 | **1,006,805** |

Iceberg has **123K extra rows** (stale duplicates), **629K fewer distinct accounts** (new registrations never synced), and its most recent data is from **Feb 5** — 20 days behind.

---

## Incident Timeline

| Date | Event |
|------|-------|
| **Feb 2025** | Tether requests a query for MiniPay registered addresses on Celo |
| **Mar 2025** | Table created in Snowflake and Iceberg share; Tether confirms daily updates working |
| **Early Apr 2025** | Tether reports the table is frozen — latest data stuck at 2025-03-03. Iceberg sync bug (Bug 1) has been silently failing since creation |
| **Nov 2025** | Tether reports the Iceberg table is empty after Databricks migration. Table was re-created via CTAS, picking up a snapshot with duplicates |
| **Feb 2026** | Investigation reveals both bugs: (1) Iceberg sync never fires due to constant `TO_TIMESTAMP_NTZ(0)` incremental key, (2) dbt model creates duplicates due to composite `unique_key`. Fixes opened in dbt#3172 and gokustats#5138 |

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

**The issue:** `unique_key=["account", "first_tx"]` treats `(account, first_tx)` as a composite key. The `MIN(block_timestamp)` in the SELECT is computed **only within the 7-day incremental window**, not across all time. This means a different window can produce a different `first_tx` for the same account, and the composite key treats each one as a distinct row.

#### How one re-registration creates the first duplicate

Take account `0x9611...0132`. It originally registered on **2025-11-18**, so the table has:

```
(0x9611...0132, 2025-11-18 12:27:33)
```

The account calls the registration function again on **2026-02-13**. The next incremental run's 7-day window covers roughly Feb 6–now. Within that window the only trace for this account is Feb 13, so `MIN(block_timestamp) = 2026-02-13 05:50:51`.

dbt MERGE looks for `(0x9611...0132, 2026-02-13 05:50:51)` in the target. No match — the existing row has `first_tx = 2025-11-18`. So it **INSERTs**:

```
(0x9611...0132, 2025-11-18 12:27:33)   ← original
(0x9611...0132, 2026-02-13 05:50:51)   ← duplicate
```

#### How the sliding window compounds duplicates

The account calls the contract again on Feb 14 and Feb 15. For a few days the window still includes the Feb 13 trace, so `MIN` stays `2026-02-13` and the MERGE matches the second row — no new duplicate yet.

But the window slides forward. Once it starts at **Feb 14** (i.e., `max(first_tx)` across the table has advanced enough), the Feb 13 trace falls out:

```sql
MIN(block_timestamp) = 2026-02-14 06:20:44   -- Feb 13 no longer in window
```

MERGE looks for `(0x9611...0132, 2026-02-14 06:20:44)` — no match against either existing row → INSERT. Same thing happens when Feb 14 falls out → `MIN` becomes Feb 15 → another INSERT. Each time the window slides past a re-registration trace, a new duplicate materializes:

```
account                                     | first_tx
0x961120132e77e3903a5fc200f3f977bd5e190132   | 2025-11-18 12:27:33   ← original
0x961120132e77e3903a5fc200f3f977bd5e190132   | 2026-02-13 05:50:51   ← duplicate (window included Feb 13)
0x961120132e77e3903a5fc200f3f977bd5e190132   | 2026-02-14 06:20:44   ← duplicate (window slid past Feb 13)
0x961120132e77e3903a5fc200f3f977bd5e190132   | 2026-02-15 16:27:30   ← duplicate (window slid past Feb 14)
```

#### Why it compounds over time

The duplicate count grew from ~25,963 (Feb 23) to ~37,550 (Feb 25) — **12K new duplicates in 2 days**. This is because:

1. ~14% of accounts have re-registered at least once (16M traces → 13.7M distinct accounts)
2. Every incremental run slides the window forward
3. Each slide can create new duplicates for any account whose re-registration traces straddle the window boundary
4. Old duplicates are never cleaned up — the window only looks at recent data

#### Two conditions required

Both must be true for a duplicate to appear:

1. **Composite unique_key** — `["account", "first_tx"]` means a different `first_tx` is a different key, so dbt treats it as a new row
2. **Re-registration within the incremental window** — the account must have called the contract again recently enough that the 7-day window picks up the trace, and then the `MIN` shifts as the window slides

Accounts that registered once and never called the contract again are unaffected — their `MIN(block_timestamp)` is the same regardless of the window.

#### The fix

`unique_key="account"` makes dbt MERGE match on account alone. Re-registrations still produce a different windowed `MIN(block_timestamp)`, but the MERGE finds the existing row by account and UPDATEs `first_tx` instead of inserting. The full-refresh after merging recomputes the true global `MIN` for every account, eliminating all 37,550 existing duplicates. The table should have exactly 1 row per account with the **earliest** `first_tx`.

---

## How the dbt Model Works

The model reads from `fact_celo_traces` (Celo blockchain trace data) and extracts MiniPay wallet registrations:

1. **Source:** `PC_DBT_DB.PROD.FACT_CELO_TRACES` — all Celo trace-level data
2. **Filter:** Traces where `from_address` = `0xc245ed03ed53cf862a274a76dcd94549ce1e0401` (MiniPay factory contract) and `input` starts with `0xb71aae46` (specific function selector) and `status = 1` (successful)
3. **Extract:** The wallet address is parsed from the trace input data: `lower('0x' || substr(input, 163, 40))`
4. **Aggregate:** `MIN(block_timestamp)` gives the first registration time per account
5. **Incremental:** 7-day lookback from `MAX(first_tx)`, grouped by account

**The model runs in the closed-source Dagster dbt project** (`artemis_snowflake_closed_source`), NOT in the open-source `~/dbt` project. It runs on the `SMALL` warehouse via `SERVICE_DAGSTER`.

---

## Upstream Data Reconciliation

To verify the model is complete and correct, we compared against the upstream source (`fact_celo_traces`) directly:

| Metric | Value |
|--------|------:|
| Matching traces (factory contract + function selector + status=1) | 16,040,552 |
| Distinct accounts from traces | 13,728,476 |
| Distinct accounts in `minipay_registered_addresses` | 13,728,476 |
| Re-registration rate (traces / distinct accounts - 1) | ~14% |
| Duplicate rows in model (total - distinct) | 37,550 |

**Key findings:**
- The **distinct account count matches perfectly** between the upstream traces and the model — no accounts are missing or fabricated
- The 16M traces → 13.7M distinct accounts gap represents ~14% of accounts calling the registration function more than once (re-registrations)
- The 37,550 duplicate rows in the model are purely an artifact of the compound `unique_key` bug — the dbt MERGE inserts a new row when re-registration produces a different `MIN(block_timestamp)` within the 7-day incremental window
- After a full-refresh with `unique_key="account"`, the model will have exactly 13,728,476 rows (one per account)

---

## Fix Plan

### Part 1: Fix the dbt Model (Bug 2)

**File to change:** `gokustats-back-end/artemis_dagster/dbt_transform/snowflake/models/projects/standard_8d737a18/minipay_registered_addresses.sql`

**Change the `unique_key` from composite to single:**

```sql
-- BEFORE:
{{config(materialized="incremental", snowflake_warehouse="STANDARD_8D737A18", unique_key=["account", "first_tx"])}}

-- AFTER:
{{config(materialized="incremental", incremental_strategy="merge", snowflake_warehouse="STANDARD_8D737A18", unique_key="account", merge_exclude_columns=["first_tx"])}}
```

Three changes work together:
- `unique_key="account"` — MERGE matches on account alone, so re-registrations update instead of insert
- `merge_exclude_columns=["first_tx"]` — prevents the MERGE UPDATE from overwriting the historical `first_tx` with the windowed `MIN(block_timestamp)`. Without this, a re-registration within the 7-day window would regress `first_tx` to the window's MIN
- `lower()` on the extracted address — defensive hex normalization (ABI-encoded calldata can contain mixed-case hex depending on the provider)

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
Step 1: Merge dbt#3172 (SQL model fix — unique_key + merge_exclude_columns + lower() + ref())
         ↓
Step 2: Run: dbt run -s minipay_registered_addresses --full-refresh
         ↓
Step 3: Verify Snowflake is clean (0 duplicates, total = distinct = ~13.7M)
         ↓
Step 4: Merge gokustats#5138 (Iceberg sync fix — incremental_key + join_keys)
         ↓
Step 5: One-time Iceberg wipe+reload (Option A or B above)
         ↓
Step 6: Verify Snowflake ↔ Iceberg parity
         ↓
Step 7: Wait for next scheduled sync (4 hours), verify it works
```

The fixes are in **two repos** — dbt#3172 must merge first (Steps 1-3) before gokustats#5138 (Steps 4-5), because the Iceberg sync will inherit whatever state Snowflake is in.

---

## Files to Change

| File | Change | Repo / PR |
|------|--------|-----------|
| `models/staging/standard_8d737a18/minipay_registered_addresses.sql` | Change `unique_key` to `"account"`, add `merge_exclude_columns=["first_tx"]`, add `lower()` on address, use `ref()` instead of `source()` | `dbt` / [#3172](https://github.com/anthropics/dbt/pull/3172) |
| `artemis_dagster/extract_load/misc_sources/snowflake_to_databricks_share/snowflake_to_databricks_share.py` (lines 315-322) | Change `incremental_key="TO_TIMESTAMP_NTZ(0)"` to `incremental_key="first_tx"`, change `join_keys=["account", "first_tx"]` to `join_keys=["account"]` | `gokustats-back-end` / [#5138](https://github.com/anthropics/gokustats-back-end/pull/5138) |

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
-- Expected: total_rows = distinct_accounts (should be ~13.7M)

-- V3: Data range is sensible
SELECT
  MIN(first_tx) AS earliest,
  MAX(first_tx) AS latest,
  COUNT(*) AS total
FROM PC_DBT_DB.PROD.MINIPAY_REGISTERED_ADDRESSES;
-- Expected: earliest ~2023-08-29, latest ~today, total ~13.7M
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
- **Risk of this fix:** Low. The table is small (~13.7M rows, ~394 MB), the fix is straightforward (unique key + incremental key), and the full-refresh + Iceberg reload are well-understood operations used successfully for the Plasma incident on Feb 23.
- **The original code comment was misleading:** Line 321 says `# Setting incremental_key to TO_TIMESTAMP_NTZ(0) so that we can do a full refresh every time` — the author intended a full refresh, but the DELETE+INSERT pattern requires the incremental key to be >= the cutoff date. A constant from 1970 will never satisfy that condition. The fix addresses the *intent* of the original code.

---

*Created 2026-02-23, updated 2026-02-25. See `tether_delivery_suite_testing_guide.md` for the broader testing plan and `plasma_transfers_standard_data_gap_incident.md` for the related Plasma incident.*
