# Incident Report: Plasma Transfers Standard Table Data Gap

**Date:** 2026-02-23
**Author:** Chris Rogers
**Status:** Resolved
**Related:** Bloomberg/Tether firedrill (Feb 20, 2026)

---

## 1. Incident Summary

A client querying `art_share.plasma.fact_plasma_transfers_standard_8d737a18` for USDT0 (`ASSET_SYMBOL = 'usdt0'`) reported anomalously low transfer counts during Feb 1-10, 2026. Investigation confirmed **890,161 rows were missing** from the Snowflake production table, and that the Databricks Iceberg delivery table inherited the same gap.

| Date | Expected (upstream) | Actual (standard) | Missing |
|------|---:|---:|---:|
| Feb 1 | 64,736 | 33,927 | 30,809 |
| Feb 2 | 97,861 | 47,862 | 49,999 |
| Feb 3 | 121,313 | 2,877 | 118,436 |
| **Feb 4** | **371,422** | **0** | **371,422** |
| Feb 5 | 137,201 | 581 | 136,620 |
| Feb 6 | 122,211 | 61,163 | 61,048 |
| Feb 7 | 79,930 | 40,167 | 39,763 |
| Feb 8 | 73,103 | 36,918 | 36,185 |
| Feb 9 | 87,283 | 43,642 | 43,641 |
| Feb 10 | 78,165 | 75,927 | 2,238 |
| **Total** | **1,233,225** | **343,064** | **890,161** |

The gap converged to zero on Feb 11 and all subsequent dates were correct.

---

## 2. Root Cause: Sibling Lineage Not Refreshed

### 2.1 The Lineage Fork

`fact_plasma_token_transfers` is a shared ancestor that forks into two independent downstream branches:

```
                     fact_plasma_token_transfers
                        ┌─────────┴─────────┐
                        │                   │
               fact_plasma_transfers    fact_plasma_stablecoin_transfers
               (ALL ERC20 + native)     (stablecoins only)
                        │                   │
  fact_plasma_transfers_standard    fact_plasma_stablecoin_transfers_standard
         _8d737a18                          _8d737a18
         ❌ NOT refreshed                   ✅ Refreshed by colleague
```

### 2.2 Sequence of Events

1. **~Feb 1**: `fact_plasma_token_transfers` developed a data gap (upstream Goldsky source issue), causing both sibling branches to have incomplete data.
2. **~Feb 20**: A colleague ran `dbt run -s +fact_plasma_stablecoin_transfers_standard_8d737a18 --full-refresh`. The `+` selector refreshes all **upstream** models, which includes `fact_plasma_token_transfers`. This fixed the token transfers table and the entire stablecoin branch.
3. **The sibling was missed**: `fact_plasma_transfers` and `fact_plasma_transfers_standard_8d737a18` are **not upstream** of the stablecoin model — they are siblings. The `+` selector does not reach sideways. They were not refreshed.
4. **Incremental lookback too narrow**: `fact_plasma_transfers` uses `WHERE block_timestamp >= (SELECT MAX(block_timestamp) FROM {{ this }})` — forward-only, no backfill. `fact_plasma_transfers_standard_8d737a18` uses a 3-day lookback. Neither can self-heal historical gaps.
5. **`fact_plasma_transfers` eventually self-healed** via incremental runs catching up, but `fact_plasma_transfers_standard_8d737a18` — created on Feb 20 from the still-gapped `fact_plasma_transfers` — retained the gap.
6. **Iceberg inherited the gap**: The Dagster sync (`snowflake_to_databricks_share_refresh_job`, every 4 hours, 1-day lookback) faithfully copied the gapped data to the Iceberg table the client queries.

### 2.3 Why This Wasn't Caught

- **No tests exist** on any `fact_*_transfers_standard_8d737a18` model. The only test YMLs in `models/staging/standard_8d737a18/` cover the stablecoin breakdown silver tables and Aptos balances.
- **No cross-surface validation** between Snowflake prod and Iceberg.
- **No row count anomaly detection** that would flag a >50% day-over-day drop.
- **No sibling-awareness** in the refresh workflow — the operator refreshed one branch without realizing the sibling branch shares the same upstream gap.

### 2.4 Symbol Mapping Note

The same underlying USDT0 token (`0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb`) appears as different symbols in each table:
- `fact_plasma_transfers_standard_8d737a18`: `usdt0` (from `dim_coingecko_token_map`)
- `fact_plasma_stablecoin_transfers_standard_8d737a18`: `USDT` (from `fact_plasma_stablecoin_contracts`)

This is not a bug — the stablecoin pipeline uses a curated contract list with canonical symbols, while the general transfers pipeline uses coingecko-sourced symbols. But it means cross-table comparisons require joining on `contract_address`, not `asset_symbol`.

---

## 3. Resolution

### 3.1 Snowflake Production Fix

```bash
cd ~/dbt
dbt run -s fact_plasma_transfers_standard_8d737a18 --full-refresh
```

The upstream `fact_plasma_transfers` already had correct data by this point. The full-refresh rebuilt the standard table from scratch, restoring all 890K missing rows.

### 3.2 Iceberg Backfill

Alex Kan temporarily changed the Dagster sync lookback from `-1` day to `-30` days in `snowflake_to_databricks_share.py` and triggered the job locally:

```bash
dagster job execute -f artemis_dagster/misc_definitions.py -j snowflake_to_databricks_share_refresh_job
```

This DELETE+INSERTed 30 days of data across all Iceberg tables, closing the gap. The lookback was reverted to `-1` after the run.

### 3.3 Verification

Post-fix comparison confirmed $0 gap across all dates:

```sql
-- PROOF: Snowflake prod vs Iceberg, post-fix
WITH snowflake AS (
  SELECT DATE_DAY AS dt, COUNT(*) AS cnt
  FROM PC_DBT_DB.PROD.FACT_PLASMA_TRANSFERS_STANDARD_8D737A18
  WHERE ASSET_SYMBOL = 'usdt0'
    AND DATE_DAY BETWEEN '2026-01-28' AND '2026-02-12'
  GROUP BY DATE_DAY
),
iceberg AS (
  SELECT DATE_DAY AS dt, COUNT(*) AS cnt
  FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1."plasma"
    ."fact_plasma_transfers_standard_8d737a18"
  WHERE ASSET_SYMBOL = 'usdt0'
    AND DATE_DAY BETWEEN '2026-01-28' AND '2026-02-12'
  GROUP BY DATE_DAY
)
SELECT
  COALESCE(s.dt, i.dt) AS dt,
  s.cnt AS snowflake_prod,
  i.cnt AS iceberg,
  COALESCE(s.cnt, 0) - COALESCE(i.cnt, 0) AS gap
FROM snowflake s
FULL OUTER JOIN iceberg i ON s.dt = i.dt
ORDER BY dt;
```

**Result: All zeros across all dates.**

### 3.4 Full Cross-Surface Audit: All Databricks Share Tables (2026-02-23)

After the Iceberg backfill, we validated **every table** in the Databricks share (`snowflake_to_databricks_share.py`) against its Snowflake production counterpart. Date range: Jan 28 - Feb 15, 2026 (the incident window).

**Transfer Tables (Jan 28 - Feb 15):**

| Table | Snowflake | Iceberg | Gap | Status |
|-------|---:|---:|---:|:---:|
| `plasma.fact_plasma_transfers_standard_8d737a18` | 196,343,784 | 196,343,784 | 0 | PASS |
| `plasma.fact_plasma_stablecoin_transfers_standard_8d737a18` | 2,150,495 | 2,150,495 | 0 | PASS |
| `aptos.fact_aptos_transfers_standard_8d737a18` | 317,535,038 | 317,535,038 | 0 | PASS |
| `aptos.fact_aptos_stablecoin_withdraw_deposit_transfers_8d737a18` | 95,208,271 | 95,208,271 | 0 | PASS |
| `celo.fact_celo_transfers_standard_8d737a18` | 241,434,843 | 241,434,843 | 0 | PASS |
| `celo.fact_celo_stablecoin_transfers_standard_8d737a18` | 208,347,306 | 208,347,306 | 0 | PASS |
| `hyperevm.fact_hyperevm_transfers_standard_8d737a18` | 23,775,283 | 23,775,283 | 0 | PASS |
| `hyperevm.fact_hyperevm_stablecoin_transfers_standard_8d737a18` | 5,992,500 | 5,992,500 | 0 | PASS |
| `kaia.fact_kaia_transfers_standard_8d737a18` | 8,046,273 | 8,046,273 | 0 | PASS |
| `kaia.fact_kaia_stablecoin_transfers_standard_8d737a18` | 1,145,714 | 1,145,714 | 0 | PASS |

**Tether Aggregation Tables (Jan 28 - Feb 15):**

| Table | Snowflake | Iceberg | Gap | Status |
|-------|---:|---:|---:|:---:|
| `tether.agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18` | 316/day | 316/day | 0 | PASS |
| `tether.agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18` | 38 | 38 | 0 | PASS |
| `tether.agg_daily_stablecoin_breakdown_binance_bridge_standard_8d737a18` | 38 | 38 | 0 | PASS |
| `tether.dexs_quote_assets` | 11,419 | 11,419 | 0 | PASS |
| `tether.perp_quote_assets` | 19 | 19 | 0 | PASS |

**Known Issue: `tether.minipay_registered_addresses`**

| Metric | Snowflake | Iceberg |
|--------|---:|---:|
| Total rows | 13,639,702 | 13,889,360 |
| Distinct accounts | 13,613,739 | 13,099,039 |

Iceberg has **249,658 more rows** but **514,700 fewer distinct accounts** than Snowflake — indicating duplicate and stale rows. Root cause: the table's sync config uses `incremental_key="TO_TIMESTAMP_NTZ(0)"` (epoch zero, 1970-01-01), which means:

```
DELETE FROM iceberg WHERE TO_TIMESTAMP_NTZ(0) >= '2026-01-24'  →  deletes NOTHING (1970 < 2026)
INSERT INTO iceberg SELECT * WHERE TO_TIMESTAMP_NTZ(0) >= '2026-01-24'  →  inserts NOTHING
```

The DELETE+INSERT sync logic never executes for this table. It's only populated by the initial `CREATE ICEBERG TABLE ... AS SELECT` (CTAS) and is never refreshed. The Snowflake table has since had rows added/modified, but Iceberg is frozen at the CTAS snapshot.

**Remediation:** This table needs a manual truncate + full re-insert:
```sql
DELETE FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1."tether"."minipay_registered_addresses"
WHERE TRUE;

INSERT INTO ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1."tether"."minipay_registered_addresses"
SELECT * FROM PC_DBT_DB.PROD.MINIPAY_REGISTERED_ADDRESSES;
```

**Longer-term fix:** Change the sync logic for tables without a real incremental key to use TRUNCATE+INSERT instead of the DELETE+INSERT pattern.

### 3.5 Sibling Lineage Cross-Check (All Chains)

We also verified that no other chain has the same sibling-lineage gap that affected Plasma (where `_transfers_standard` has fewer rows than `_stablecoin_transfers_standard` for the same contracts). For each chain, we checked whether `transfers_standard` had any day where its total count was lower than `stablecoin_transfers_standard`.

| Chain | Sibling Gap Found? |
|-------|:---:|
| Plasma | No (fixed) |
| Aptos | No |
| Celo | No |
| HyperEVM | No |
| Kaia | No |

**All chains clean.** No other chain has the sibling-lineage gap pattern.

---

## 4. Diagnostic SQL Toolkit

These queries can be reused by analysts for future incidents involving any `_standard_8d737a18` transfer table. Replace `plasma` and `usdt0` / `0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb` as needed.

### 4.1 Layer-by-Layer Row Count Comparison

Traces USDT0 counts through every layer of the pipeline for a given date range. Identifies exactly which layer introduces the gap.

```sql
-- DIAGNOSTIC-1: Four-layer row count comparison for a specific contract
-- Layers: token_transfers → transfers (union) → standard → iceberg
-- Adjust chain name, contract address, and date range as needed
WITH token AS (
  SELECT DATE(BLOCK_TIMESTAMP) AS dt, COUNT(*) AS cnt
  FROM PC_DBT_DB.PROD.FACT_PLASMA_TOKEN_TRANSFERS
  WHERE CONTRACT_ADDRESS = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
    AND BLOCK_TIMESTAMP >= '2026-01-28' AND BLOCK_TIMESTAMP < '2026-02-13'
  GROUP BY dt
),
transfers AS (
  SELECT DATE(BLOCK_TIMESTAMP) AS dt, COUNT(*) AS cnt
  FROM PC_DBT_DB.PROD.FACT_PLASMA_TRANSFERS
  WHERE CONTRACT_ADDRESS = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
    AND BLOCK_TIMESTAMP >= '2026-01-28' AND BLOCK_TIMESTAMP < '2026-02-13'
  GROUP BY dt
),
standard AS (
  SELECT DATE_DAY AS dt, COUNT(*) AS cnt
  FROM PC_DBT_DB.PROD.FACT_PLASMA_TRANSFERS_STANDARD_8D737A18
  WHERE ASSET_SYMBOL = 'usdt0'
    AND DATE_DAY BETWEEN '2026-01-28' AND '2026-02-12'
  GROUP BY DATE_DAY
),
iceberg AS (
  SELECT DATE_DAY AS dt, COUNT(*) AS cnt
  FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1."plasma"
    ."fact_plasma_transfers_standard_8d737a18"
  WHERE ASSET_SYMBOL = 'usdt0'
    AND DATE_DAY BETWEEN '2026-01-28' AND '2026-02-12'
  GROUP BY DATE_DAY
)
SELECT
  COALESCE(tk.dt, tr.dt, s.dt, i.dt) AS dt,
  tk.cnt AS token_xfers,
  tr.cnt AS transfers,
  s.cnt AS standard,
  i.cnt AS iceberg,
  COALESCE(tk.cnt,0) - COALESCE(tr.cnt,0) AS token_vs_transfers,
  COALESCE(tr.cnt,0) - COALESCE(s.cnt,0)  AS transfers_vs_standard,
  COALESCE(s.cnt,0)  - COALESCE(i.cnt,0)  AS standard_vs_iceberg
FROM token tk
FULL OUTER JOIN transfers tr ON tk.dt = tr.dt
FULL OUTER JOIN standard s ON COALESCE(tk.dt, tr.dt) = s.dt
FULL OUTER JOIN iceberg i ON COALESCE(tk.dt, tr.dt, s.dt) = i.dt
ORDER BY dt
LIMIT 30;
```

**How to read the results:**
- `token_vs_transfers > 0`: Gap introduced at `fact_{chain}_transfers` (incremental not backfilling)
- `transfers_vs_standard > 0`: Gap introduced at `fact_{chain}_transfers_standard_8d737a18` (stale full-refresh or incremental)
- `standard_vs_iceberg > 0`: Gap in Databricks Iceberg sync (lookback too short)

### 4.2 Stablecoin vs Transfers Cross-Check

Compares the stablecoin-specific table against the general transfers table for a given contract. Useful for verifying that both sibling branches have the same data.

```sql
-- DIAGNOSTIC-2: Cross-check stablecoin_transfers_standard vs transfers_standard
-- NOTE: Symbol differs between tables (USDT vs usdt0). Join on contract_address.
WITH stablecoin AS (
  SELECT DATE_DAY AS dt, COUNT(*) AS cnt
  FROM PC_DBT_DB.PROD.FACT_PLASMA_STABLECOIN_TRANSFERS_STANDARD_8D737A18
  WHERE LOWER(ASSET_SYMBOL) IN ('usdt', 'usdt0')
    AND DATE_DAY BETWEEN '2026-01-28' AND '2026-02-12'
  GROUP BY DATE_DAY
),
transfers AS (
  SELECT DATE_DAY AS dt, COUNT(*) AS cnt
  FROM PC_DBT_DB.PROD.FACT_PLASMA_TRANSFERS_STANDARD_8D737A18
  WHERE CONTRACT_ADDRESS = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
    AND DATE_DAY BETWEEN '2026-01-28' AND '2026-02-12'
  GROUP BY DATE_DAY
)
SELECT
  COALESCE(s.dt, t.dt) AS dt,
  s.cnt AS stablecoin_std,
  t.cnt AS transfers_std,
  COALESCE(s.cnt,0) - COALESCE(t.cnt,0) AS delta
FROM stablecoin s
FULL OUTER JOIN transfers t ON s.dt = t.dt
ORDER BY dt
LIMIT 30;
```

**Expected:** Both should match for the same contract. If `delta > 0`, the transfers table is behind (needs backfill). If `delta < 0`, the stablecoin table is behind.

### 4.3 Snowflake vs Iceberg Surface Comparison

Generic cross-surface check applicable to any synced table.

```sql
-- DIAGNOSTIC-3: Snowflake prod vs Iceberg row count by day
-- Template: replace {CHAIN}, {TABLE}, {ASSET_FILTER}
WITH snowflake AS (
  SELECT DATE_DAY AS dt, COUNT(*) AS cnt
  FROM PC_DBT_DB.PROD.{TABLE}
  WHERE {ASSET_FILTER}
    AND DATE_DAY BETWEEN DATEADD('day', -30, CURRENT_DATE) AND CURRENT_DATE
  GROUP BY DATE_DAY
),
iceberg AS (
  SELECT DATE_DAY AS dt, COUNT(*) AS cnt
  FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1."{CHAIN}"."{TABLE_LOWER}"
  WHERE {ASSET_FILTER}
    AND DATE_DAY BETWEEN DATEADD('day', -30, CURRENT_DATE) AND CURRENT_DATE
  GROUP BY DATE_DAY
)
SELECT
  COALESCE(s.dt, i.dt) AS dt,
  s.cnt AS snowflake,
  i.cnt AS iceberg,
  COALESCE(s.cnt,0) - COALESCE(i.cnt,0) AS gap
FROM snowflake s
FULL OUTER JOIN iceberg i ON s.dt = i.dt
WHERE COALESCE(s.cnt,0) - COALESCE(i.cnt,0) != 0
ORDER BY dt
LIMIT 30;
```

### 4.4 Table Freshness Dashboard

Quick check across all stakeholder-facing tables.

```sql
-- DIAGNOSTIC-4: Freshness of all standard_8d737a18 tables
SELECT
  table_name,
  row_count,
  last_altered,
  DATEDIFF('hour', last_altered, CURRENT_TIMESTAMP()) AS hours_since_update
FROM PC_DBT_DB.INFORMATION_SCHEMA.TABLES
WHERE table_schema = 'PROD'
  AND table_name LIKE '%STANDARD_8D737A18'
ORDER BY hours_since_update DESC
LIMIT 30;
```

---

## 5. Testing Gap Analysis

### 5.1 Current State

| Model Category | Count | Test YMLs | Coverage |
|----------------|-------|-----------|----------|
| `agg_*_standard_8d737a18_silver` | 2 | 2 (latest_day_complete, unique, not_null) | Partial |
| `agg_*_standard_8d737a18` (gold) | 3 | 0 | **None** |
| `fact_*_transfers_standard_8d737a18` | 6 | 0 | **None** |
| `fact_*_stablecoin_transfers_standard_8d737a18` | 7 | 0 | **None** |
| `fact_*_balances_standard_8d737a18` | 2 | 1 (balance >= 0) | Minimal |
| Other (`dexs_quote_assets`, `perp_quote_assets`, `minipay`) | 3 | 0 | **None** |
| **Total** | **23** | **3** | **13%** |

### 5.2 What Would Have Caught This Incident

| Test Type | Would Have Caught? | Explanation |
|-----------|-------------------|-------------|
| `latest_day_complete` | No | The standard table had data for the latest day — the gap was historical |
| `not_null` / `unique` | No | The rows that existed were valid — the problem was missing rows |
| **Row count anomaly (day-over-day)** | **Yes** | A >50% drop from ~100K to ~2.8K on Feb 3 would trigger immediately |
| **Cross-table row count comparison** | **Yes** | Comparing `stablecoin_transfers_standard` vs `transfers_standard` for the same contract would show divergence |
| **Snowflake vs Iceberg row count** | **Yes** | After the Snowflake fix, the Iceberg gap would be flagged |
| **Upstream vs downstream row count** | **Yes** | Comparing `fact_plasma_transfers` vs `fact_plasma_transfers_standard_8d737a18` would show the gap |

---

## 6. Test Recommendations

### 6.1 Row Count Anomaly Detection (Elementary)

Elementary's `volume_anomaly` test is purpose-built for this. It uses a rolling baseline to detect days where row counts deviate significantly from the norm.

```yaml
# Proposed: _test_fact_plasma_transfers_standard_8d737a18.yml
models:
  - name: fact_plasma_transfers_standard_8d737a18
    tests:
      # Detect days where overall row count drops anomalously
      - elementary.volume_anomaly:
          timestamp_column: date_day
          where: "date_day >= DATEADD('day', -14, CURRENT_DATE())"
          sensitivity: 3  # standard deviations
          config:
            severity: warn
            tags: ["stakeholder:external", "elementary"]

      # Detect drops for specific high-value assets
      - elementary.volume_anomaly:
          timestamp_column: date_day
          where: "date_day >= DATEADD('day', -14, CURRENT_DATE()) AND ASSET_SYMBOL = 'usdt0'"
          sensitivity: 3
          config:
            severity: error
            tags: ["stakeholder:external", "elementary"]
```

This should be applied to **every** `_standard_8d737a18` transfer table. Template for all chains:

```yaml
# Apply to each chain: plasma, aptos, celo, hyperevm, kaia
# For both: fact_{chain}_transfers_standard_8d737a18
#       and: fact_{chain}_stablecoin_transfers_standard_8d737a18
```

### 6.2 Cross-Table Sibling Consistency (Custom dbt Test)

A custom generic test that compares row counts between the transfers and stablecoin_transfers standard tables for shared contracts. This directly catches the sibling-lineage issue.

```sql
-- Macro: tests/generic/sibling_row_count_consistency.sql
{% test sibling_row_count_consistency(model, sibling_model, join_column, date_column, tolerance_pct=20) %}

with model_counts as (
  select {{ date_column }} as dt, count(*) as cnt
  from {{ model }}
  where {{ date_column }} >= dateadd('day', -14, current_date())
  group by {{ date_column }}
),
sibling_counts as (
  select {{ date_column }} as dt, count(*) as cnt
  from {{ ref(sibling_model) }}
  where {{ date_column }} >= dateadd('day', -14, current_date())
  group by {{ date_column }}
),
comparison as (
  select
    coalesce(m.dt, s.dt) as dt,
    m.cnt as model_count,
    s.cnt as sibling_count,
    case
      when s.cnt > 0
      then abs(m.cnt - s.cnt) * 100.0 / s.cnt
      else null
    end as pct_diff
  from model_counts m
  full outer join sibling_counts s on m.dt = s.dt
)
-- Fail if any day shows >tolerance_pct% divergence
-- (transfers table should always have >= stablecoin rows)
select *
from comparison
where model_count < sibling_count * (1 - {{ tolerance_pct }} / 100.0)
   or model_count is null

{% endtest %}
```

Usage:

```yaml
models:
  - name: fact_plasma_transfers_standard_8d737a18
    tests:
      - sibling_row_count_consistency:
          sibling_model: fact_plasma_stablecoin_transfers_standard_8d737a18
          join_column: contract_address
          date_column: date_day
          tolerance_pct: 20
```

### 6.3 Upstream-Downstream Row Count Consistency (Custom dbt Test)

Detects when a downstream incremental model falls behind its upstream source.

```sql
-- Macro: tests/generic/upstream_row_count_consistency.sql
{% test upstream_row_count_consistency(model, upstream_model, date_column, upstream_date_expr, contract_filter=None, tolerance_pct=5) %}

with downstream as (
  select {{ date_column }} as dt, count(*) as cnt
  from {{ model }}
  where {{ date_column }} >= dateadd('day', -14, current_date())
  {% if contract_filter %}
    and {{ contract_filter }}
  {% endif %}
  group by {{ date_column }}
),
upstream as (
  select date({{ upstream_date_expr }}) as dt, count(*) as cnt
  from {{ ref(upstream_model) }}
  where {{ upstream_date_expr }} >= dateadd('day', -14, current_date())
    and {{ upstream_date_expr }} < dateadd('day', 1, current_date())
  {% if contract_filter %}
    and {{ contract_filter }}
  {% endif %}
  group by date({{ upstream_date_expr }})
)
select
  coalesce(u.dt, d.dt) as dt,
  u.cnt as upstream_count,
  d.cnt as downstream_count,
  coalesce(u.cnt,0) - coalesce(d.cnt,0) as missing_rows
from upstream u
full outer join downstream d on u.dt = d.dt
where coalesce(u.cnt,0) - coalesce(d.cnt,0) > coalesce(u.cnt,0) * {{ tolerance_pct }} / 100.0

{% endtest %}
```

### 6.4 Snowflake vs Iceberg Cross-Surface Test (Dagster Sensor or Scheduled dbt Test)

This is harder to implement as a pure dbt test because it queries the Iceberg catalog. Two options:

**Option A: dbt test (if Iceberg is queryable from Snowflake)**

```sql
-- Macro: tests/generic/iceberg_row_count_sync.sql
{% test iceberg_row_count_sync(model, iceberg_fqn, date_column, tolerance_pct=5) %}

with snowflake as (
  select {{ date_column }} as dt, count(*) as cnt
  from {{ model }}
  where {{ date_column }} >= dateadd('day', -7, current_date())
  group by {{ date_column }}
),
iceberg as (
  select {{ date_column }} as dt, count(*) as cnt
  from {{ iceberg_fqn }}
  where {{ date_column }} >= dateadd('day', -7, current_date())
  group by {{ date_column }}
)
select
  coalesce(s.dt, i.dt) as dt,
  s.cnt as snowflake_count,
  i.cnt as iceberg_count,
  coalesce(s.cnt,0) - coalesce(i.cnt,0) as gap
from snowflake s
full outer join iceberg i on s.dt = i.dt
where abs(coalesce(s.cnt,0) - coalesce(i.cnt,0)) > coalesce(s.cnt,0) * {{ tolerance_pct }} / 100.0

{% endtest %}
```

**Option B: Dagster sensor (runs after each sync)**

Add a post-sync validation step to `snowflake_to_databricks_share_refresh_job` that compares row counts for the last 7 days between Snowflake and Iceberg for each table. Alert on >5% divergence.

### 6.5 Elementary Freshness and Schema Tests

```yaml
# Baseline Elementary tests for all standard_8d737a18 models
models:
  - name: fact_plasma_transfers_standard_8d737a18
    tests:
      # Freshness: fail if latest data is >2 days old
      - elementary.freshness_anomaly:
          timestamp_column: date_day
          config:
            severity: error

      # Schema: fail if columns are added/removed unexpectedly
      - elementary.schema_changes:
          config:
            severity: warn

      # Null rate: detect sudden spikes in nulls
      - elementary.column_anomalies:
          column_name: asset_symbol
          tests: ["null_rate"]
          config:
            severity: warn
```

---

## 7. Remediation Plan

### Phase 1: Immediate (This Week)

| # | Task | Owner | Effort |
|---|------|-------|--------|
| 1.1 | ~~Full-refresh `fact_plasma_transfers_standard_8d737a18`~~ | Chris | Done |
| 1.2 | ~~Iceberg backfill (30-day lookback sync)~~ | Alex Kan | Done |
| 1.3 | ~~Verify zero gap Snowflake ↔ Iceberg~~ | Chris | Done |
| 1.4 | Confirm Alex reverted the `-30` day lookback back to `-1` | Alex Kan | 5 min |
| 1.5 | Notify client that data is corrected | Chris | 10 min |

### Phase 2: Deploy Tests (Next 1-2 Weeks)

| # | Task | Owner | Effort |
|---|------|-------|--------|
| 2.1 | Install Elementary package in `packages.yml` if not already present | DE | Low |
| 2.2 | Add `elementary.volume_anomaly` tests to ALL 13 `fact_*_transfers_standard_8d737a18` and `fact_*_stablecoin_transfers_standard_8d737a18` models | DE | Medium |
| 2.3 | Implement `sibling_row_count_consistency` generic test macro | DE | Medium |
| 2.4 | Apply sibling consistency test to all 5 chain pairs (plasma, aptos, celo, hyperevm, kaia) | DE | Low |
| 2.5 | Add `elementary.freshness_anomaly` to all 23 `_standard_8d737a18` models | DE | Low |
| 2.6 | Add `elementary.volume_anomaly` to all 3 `agg_*_standard_8d737a18` gold tables (currently 0 tests) | DE | Low |

### Phase 3: Structural Improvements (2-4 Weeks)

| # | Task | Owner | Effort |
|---|------|-------|--------|
| 3.1 | Implement Snowflake ↔ Iceberg cross-surface row count check (Dagster sensor or dbt test) | DE | Medium |
| 3.2 | Add post-sync validation step to `snowflake_to_databricks_share_refresh_job` | Alex Kan | Medium |
| 3.3 | Tag all `_standard_8d737a18` models as `external_facing` in `dbt_project.yml` | DE | Low |
| 3.4 | Document the sibling lineage pattern in a runbook: "When refreshing one branch, check if the shared ancestor feeds other branches that also need refresh" | DE | Low |
| 3.5 | Consider adding a `--full-refresh` guard: a CI check or Dagster sensor that, after a full-refresh of `fact_{chain}_token_transfers`, automatically flags whether `fact_{chain}_transfers` and `fact_{chain}_stablecoin_transfers` should also be refreshed | DE | High |

### Phase 4: Ongoing Monitoring

| # | Task | Owner | Effort |
|---|------|-------|--------|
| 4.1 | Elementary dashboard showing test results, anomalies, and freshness for all `_standard_8d737a18` models | DE | Medium |
| 4.2 | Slack alerts on test failures for `external_facing` tagged models | DE | Low |
| 4.3 | Weekly manual review of Iceberg sync health (until automated in 3.1/3.2) | Alex Kan | Low |

---

## 8. Applicability to Other Chains

The sibling lineage pattern exists for **all 5 chains** with paired transfer tables:

| Chain | `_transfers_standard` Rows | `_stablecoin_transfers_standard` Rows | Same Risk? |
|-------|---:|---:|:---:|
| Plasma | 899M | 16M | Yes |
| Aptos | 9.0B | 881M | Yes |
| Celo | 4.1B | 2.6B | Yes |
| HyperEVM | 347M | 63M | Yes |
| Kaia | 4.3B | 27M | Yes |

Any future full-refresh of the stablecoin branch that originates from a shared upstream fix should trigger a check (or refresh) of the transfers branch as well. The `sibling_row_count_consistency` test (Section 6.2) would catch this automatically going forward.

---

## Appendix: Timestamp vs Date Boundary Gotcha

When comparing timestamp-based upstream tables against date-based downstream tables, be careful with `BETWEEN`:

```sql
-- BAD: Misses most of the last day (timestamp cast to midnight)
WHERE BLOCK_TIMESTAMP BETWEEN '2026-01-28' AND '2026-02-12'
-- '2026-02-12' becomes 2026-02-12 00:00:00.000, excluding 99.99% of Feb 12

-- GOOD: Use exclusive upper bound
WHERE BLOCK_TIMESTAMP >= '2026-01-28' AND BLOCK_TIMESTAMP < '2026-02-13'
```

This only affects the **upper bound** of the range. All earlier dates get their full 24 hours because the cutoff is beyond them.
