# Tether Delivery Suite: Testing & Validation Guide

**Date:** 2026-02-23
**Author:** Chris Rogers
**Audience:** Data Engineering team (especially colleagues implementing Elementary testing)
**Companion to:** `plasma_transfers_standard_data_gap_incident.md`

---

## Table of Contents

1. [Architecture Overview](#1-architecture-overview)
2. [Complete Table Inventory](#2-complete-table-inventory)
3. [Data Flow & Lineage Maps](#3-data-flow--lineage-maps)
4. [Databricks Iceberg Sync Mechanics](#4-databricks-iceberg-sync-mechanics)
5. [Current Test Coverage (Baseline)](#5-current-test-coverage-baseline)
6. [Failure Modes & What Catches Them](#6-failure-modes--what-catches-them)
7. [Diagnostic SQL Queries](#7-diagnostic-sql-queries)
8. [Elementary Test Recommendations](#8-elementary-test-recommendations)
9. [Custom Generic Test Proposals](#9-custom-generic-test-proposals)
10. [Gotchas & Observations](#10-gotchas--observations)

---

## 1. Architecture Overview

The Tether delivery suite is a set of 16 Snowflake production tables that are synced to Databricks Iceberg tables every 4 hours via a Dagster job. Tether accesses only the Iceberg tables in their Databricks workspace.

```
                     THREE DATA SURFACES
  ┌─────────────────────────────────────────────────────────┐
  │                                                         │
  │  S1: Snowflake Production (PC_DBT_DB.PROD)              │
  │      ↕ dbt models run here incrementally                │
  │                                                         │
  │  S2: Snowflake → Iceberg (via Dagster every 4hr)        │
  │      DELETE+INSERT with rolling lookback window          │
  │      ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1         │
  │                                                         │
  │  S3: Databricks (Tether reads from here)                │
  │      Iceberg tables exposed via Unity Catalog            │
  │                                                         │
  └─────────────────────────────────────────────────────────┘
```

**Key implication:** A table can be correct in S1 but stale in S2/S3 (sync lag), or correct in S2/S3 but wrong in S1 (dbt regression). Testing needs to cover both layers.

---

## 2. Complete Table Inventory

All 16 tables synced to Tether, grouped by category. Source: `snowflake_to_databricks_share.py`.

### Transfer Tables (10)

Each chain has a paired set: `_transfers_standard` (all tokens) and `_stablecoin_transfers_standard` (stablecoin-only). These are **sibling models** sharing common upstream ancestors.

| # | Iceberg Schema | Snowflake Table | Incremental Key | Join Keys |
|---|----------------|-----------------|-----------------|-----------|
| 1 | `plasma` | `fact_plasma_transfers_standard_8d737a18` | `date_day` | `transaction_hash`, `transfer_index` |
| 2 | `plasma` | `fact_plasma_stablecoin_transfers_standard_8d737a18` | `date_day` | `transaction_hash`, `transfer_index` |
| 3 | `aptos` | `fact_aptos_transfers_standard_8d737a18` | `date_day` | `transaction_hash`, `transfer_index` |
| 4 | `aptos` | `fact_aptos_stablecoin_withdraw_deposit_transfers_8d737a18` | `date_day` | `transaction_hash`, `transfer_index` |
| 5 | `celo` | `fact_celo_transfers_standard_8d737a18` | `date_day` | `transaction_hash`, `transfer_index` |
| 6 | `celo` | `fact_celo_stablecoin_transfers_standard_8d737a18` | `date_day` | `transaction_hash`, `transfer_index` |
| 7 | `hyperevm` | `fact_hyperevm_transfers_standard_8d737a18` | `date_day` | `transaction_hash`, `transfer_index` |
| 8 | `hyperevm` | `fact_hyperevm_stablecoin_transfers_standard_8d737a18` | `date_day` | `transaction_hash`, `transfer_index` |
| 9 | `kaia` | `fact_kaia_transfers_standard_8d737a18` | `date_day` | `transaction_hash`, `transfer_index` |
| 10 | `kaia` | `fact_kaia_stablecoin_transfers_standard_8d737a18` | `date_day` | `transaction_hash`, `transfer_index` |

### Tether Aggregation Tables (5)

| # | Iceberg Schema | Snowflake Table | Incremental Key | Join Keys |
|---|----------------|-----------------|-----------------|-----------|
| 11 | `tether` | `agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18` | `date_day` | `date_day`, `asset_id` |
| 12 | `tether` | `agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18` | `date` | `date`, `chain_name`, `asset_id` |
| 13 | `tether` | `agg_daily_stablecoin_breakdown_binance_bridge_standard_8d737a18` | `date` | `date`, `chain_name`, `address` |
| 14 | `tether` | `dexs_quote_assets` | `date_day` | `date_day`, `chain_name`, `chain_id`, `exchange_name`, `quote_asset` |
| 15 | `tether` | `perp_quote_assets` | `date_day` | `date_day`, `chain_name`, `chain_id`, `exchange_name`, `quote_asset` |

### Misc Tables (1)

| # | Iceberg Schema | Snowflake Table | Incremental Key | Join Keys | Notes |
|---|----------------|-----------------|-----------------|-----------|-------|
| 16 | `tether` | `minipay_registered_addresses` | `TO_TIMESTAMP_NTZ(0)` | `account`, `first_tx` | **BROKEN** sync (see [Section 10.5](#105-minipay-sync-is-broken)) |

---

## 3. Data Flow & Lineage Maps

### 3.1 Transfer Tables — The Sibling Lineage Pattern

This is the most critical lineage pattern to understand. For each EVM chain (Plasma, Celo, HyperEVM, Kaia), upstream data forks into two independent branches:

```
                     SOURCE (Goldsky/Flipside)
                              │
                    fact_{chain}_token_transfers
                         ┌────┴────┐
                         │         │
              fact_{chain}_transfers    fact_{chain}_stablecoin_transfers
              (ALL ERC20 + native)      (stablecoins only)
                         │                       │
  fact_{chain}_transfers_standard   fact_{chain}_stablecoin_transfers_standard
              _8d737a18                      _8d737a18
```

**Why this matters:** The `dbt run -s +model_name` selector goes **upstream only**. Refreshing one branch does NOT refresh its sibling. If `fact_{chain}_token_transfers` had a gap and you fix it via `+fact_{chain}_stablecoin_transfers_standard --full-refresh`, the `_transfers_standard` sibling remains gapped.

**Aptos is different:** It does NOT use the `transfers()` macro. Instead, `fact_aptos_transfers_standard_8d737a18` reads directly from `APTOS_FLIPSIDE.CORE.FACT_TRANSFERS` and `APTOS_FLIPSIDE.CORE.FACT_TRANSACTIONS`. The stablecoin equivalent is `fact_aptos_stablecoin_withdraw_deposit_transfers_8d737a18`. They share Flipside as the common ancestor but not an intermediate dbt model.

### 3.2 Aggregation Tables — Deeply Nested Upstream

```
per-chain fact_*_stablecoin_balances (12 chains)
              │
agg_daily_stablecoin_breakdown_with_labels_silver
              │
    ┌─────────┴─────────┐
    │                   │
  symbol_chain_silver   bridge_supply_silver
    │                   │
  symbol_chain_gold     bridge_supply_gold ─── binance_bridge_gold
```

**Why this matters:** The bridge supply table (`bridge_supply_standard_8d737a18_silver`) has the most complex logic in the suite. It computes `native_usd`, `not_issued_usd`, `bridged_usd`, and `net_circulation_usd` by cross-referencing premint addresses, bridge addresses, and stablecoin balance tables across 12 chains. A regression in any upstream chain's stablecoin_balances table will propagate here.

### 3.3 DEX/Perp Tables — Wide Upstream Fan

```
  base_flipside.ez_dex_swaps
  ethereum_flipside.ez_dex_swaps
  arbitrum_flipside.ez_dex_swaps        fact_pumpswap_trades
  bsc_flipside.ez_dex_swaps             fact_pumpfun_trades_full_history
  solana_flipside.ez_dex_swaps
         └──────────┬────────────┘
                    │
              dexs_quote_assets
```

```
  fact_hyperliquid_perp_trades
              │
        perp_quote_assets
```

---

## 4. Databricks Iceberg Sync Mechanics

### 4.1 The DELETE+INSERT Pattern

Every 4 hours, a Dagster job (`snowflake_to_databricks_share_refresh_job`) runs and for each of the 16 tables:

```sql
-- Step 1: Compute the lookback cutoff
SET merge_cutoff = (
    CASE
        WHEN DAYOFWEEK(CURRENT_DATE) = 0  -- Sunday
        THEN DATEADD('DAY', -7, CURRENT_DATE)
        ELSE DATEADD('DAY', -1, CURRENT_DATE)
    END
);

-- Step 2: Delete recent data from Iceberg
DELETE FROM iceberg_table WHERE date_day >= $merge_cutoff;

-- Step 3: Re-insert from Snowflake prod
INSERT INTO iceberg_table
SELECT * FROM PC_DBT_DB.PROD.snowflake_table
WHERE date_day >= $merge_cutoff;
```

### 4.2 Implications for Testing

| Scenario | Lookback = -1 day | Lookback = -7 day (Sunday) |
|----------|-------------------|---------------------------|
| Snowflake fix deployed today | Iceberg catches up within 4 hours for today's data only | Sunday run catches up for 7 days of data |
| Snowflake fix affects data >7 days ago | **NOT synced automatically** — requires manual backfill | Still not caught — need `-30` day manual override |
| Snowflake full-refresh changes historical data | Historical data in Iceberg remains stale forever | Same — the gap persists |

**Key insight:** Any fix to Snowflake tables that affects data older than 7 days requires a manual Iceberg backfill. The standard lookback window is insufficient for recovering from historical gaps.

### 4.3 The Backfill Procedure

When historical data changes in Snowflake and needs to be propagated to Iceberg:

```python
# In snowflake_to_databricks_share.py, temporarily change:
# DATEADD('DAY', -1, CURRENT_DATE)
# to:
# DATEADD('DAY', -30, CURRENT_DATE)   (or however many days need backfill)

# Then run locally:
dagster job execute -f artemis_dagster/misc_definitions.py -j snowflake_to_databricks_share_refresh_job

# Then REVERT the change.
```

---

## 5. Current Test Coverage (Baseline)

As of 2026-02-23, only **3 of 23** `_standard_8d737a18` models have test YMLs (**13% coverage**).

### Existing Tests

**File: `_test_agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18_silver.yml`**
```yaml
tests:
  - unique:
      column_name: "date_day || '-' || chain_name || '-' || contract_address"
  - latest_day_complete:
      group_by: [CHAIN_NAME, ASSET_SYMBOL]
      date_column: DATE_DAY
      row_condition: >
        DATE_DAY >= DATEADD(day, -14, CURRENT_DATE())
        AND ASSET_SYMBOL != 'USYC'
        AND CHAIN_NAME NOT IN ('solana', 'sei')
        AND NOT (ASSET_SYMBOL = 'JTRSY' AND CHAIN_NAME IN ('arbitrum','base'))
        AND NOT (ASSET_SYMBOL = 'WTGXX' AND CHAIN_NAME IN ('avalanche','optimism'))
```

**File: `_test_agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.yml`**
```yaml
tests:
  - unique:
      column_name: "date || '-' || asset_id"
  - latest_day_complete:
      group_by: [CHAIN_NAME, ASSET_SYMBOL]
      date_column: DATE
      row_condition: >
        DATE >= DATEADD(day, -14, CURRENT_DATE())
        AND ASSET_SYMBOL != 'USYC'
        AND CHAIN_NAME NOT IN ('solana', 'sei')
        AND NOT (ASSET_SYMBOL = 'WTGXX' AND CHAIN_NAME IN ('avalanche','optimism'))
```

**File: `_test_fact_aptos_stablecoin_balances_standard_8d737a18.yml`**
```yaml
tests:
  - dbt_utils.expression_is_true:
      expression: >
        (select count(*)
         from {{ ref('fact_aptos_stablecoin_balances_standard_8d737a18') }}
         where balance < -1e-9 or balance_native < -1e-9) = 0
```

### What Has NO Tests

| Category | Models | Tests |
|----------|--------|-------|
| All 10 transfer tables | `fact_*_transfers_standard_8d737a18` | **None** |
| All 2 stablecoin balance tables | `fact_*_stablecoin_balances_standard_8d737a18` (Solana) | **None** |
| 3 gold aggregation tables | `agg_*_standard_8d737a18` (non-silver) | **None** |
| DEX/Perp tables | `dexs_quote_assets`, `perp_quote_assets` | **None** |
| Minipay | `minipay_registered_addresses` | **None** |

### What the Existing Tests Would NOT Catch

| Incident Type | `latest_day_complete` | `unique` | `not_null` |
|---------------|:---:|:---:|:---:|
| Historical data gap (e.g., Feb 1-10 missing rows) | No — latest day had data | No | No |
| Sibling lineage not refreshed | No | No | No |
| Iceberg sync lag | No — test runs against Snowflake only | No | No |
| Bridge supply regression (wrong values, not missing rows) | No | No | No |
| Day-over-day volume drop >50% | No | No | No |

---

## 6. Failure Modes & What Catches Them

This is the core reference for designing tests. Each row is a real or plausible failure mode, what would detect it, and the recommended test.

| # | Failure Mode | Real Incident? | Detection Method | Recommended Test |
|---|-------------|:-:|----------------|------------------|
| 1 | **Sibling branch not refreshed after shared upstream fix** | Yes (Plasma, Feb 2026) | Cross-table row count comparison | `sibling_row_count_consistency` (custom) |
| 2 | **Iceberg sync stale beyond lookback window** | Yes (Plasma, Feb 2026) | Snowflake vs Iceberg row count | `iceberg_row_count_sync` (custom) or Dagster sensor |
| 3 | **Bridge supply component regression (values wrong, not missing)** | Yes (Feb 3-20, 2026, PR #2972) | Value range checks, day-over-day continuity | `elementary.column_anomalies`, `dbt_utils.expression_is_true` |
| 4 | **Upstream source gap (Goldsky/Flipside outage)** | Plausible | Day-over-day row count anomaly | `elementary.volume_anomaly` |
| 5 | **Forward-only incremental misses historical gap** | Design pattern | Upstream vs downstream row count | `upstream_row_count_consistency` (custom) |
| 6 | **Schema change in upstream source** | Plausible | Column existence/type checks | `elementary.schema_changes` |
| 7 | **Incremental model stale (no new data for >N hours)** | Plausible | Freshness check | `elementary.freshness_anomaly` |
| 8 | **Table synced with broken incremental key** | Yes (`minipay`, ongoing) | Row count divergence, duplicate detection | `iceberg_row_count_sync` + `unique` test |
| 9 | **Symbol mapping divergence between sibling tables** | By design (not a bug) | N/A | Documented as expected — join on `contract_address`, not `asset_symbol` |
| 10 | **NULL values in critical columns** | Plausible | Null rate monitoring | `elementary.column_anomalies` with `null_rate` |

---

## 7. Diagnostic SQL Queries

These queries are the ones we used during the Feb 2026 Plasma incident, generalized for reuse. Every query uses full FQN and includes LIMIT clauses per CLAUDE.md query discipline.

### 7.1 Full Pipeline Diff: All Layers + Both Sibling Branches (EVM Chains)

Traces a specific contract through every layer of both pipeline branches and their Iceberg counterparts. This is the single most useful diagnostic query — it shows exactly where a gap was introduced and whether both sibling branches agree.

Replace `plasma`, the contract address, and dates as needed. Works for: plasma, celo, hyperevm, kaia (EVM chains using the `transfers()` macro). NOT for aptos (different upstream pattern).

```
Pipeline layers traced:

  L1: fact_{chain}_token_transfers        (raw ERC20 events from source)
  L2: fact_{chain}_transfers              (UNION of native + token, via transfers() macro)
       ├── L3:  _transfers_standard       (standardized for delivery)
       │    └── L4:  Iceberg              (what Tether sees in Databricks)
       └── L3b: _stablecoin_transfers_standard  (sibling branch, stablecoins only)
            └── L4b: Iceberg sibling
```

```sql
-- DIAGNOSTIC-1: Full pipeline layer-by-layer diff with both sibling branches
-- Plasma USDT0 example — replace chain/contract/dates as needed
--
-- IMPORTANT: The two sibling tables have different schemas:
--   _transfers_standard has CONTRACT_ADDRESS (with 0x prefix)
--   _stablecoin_transfers_standard does NOT have CONTRACT_ADDRESS — use ASSET_ID instead
--   ASSET_ID format: eip155:{chain_id}:{address_without_0x}
--   e.g., CONTRACT_ADDRESS = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
--     →        ASSET_ID = 'eip155:9745:b8ce59fc3717ada4c02eadf9682a9e934f625ebb'
--
WITH token_transfers AS (
  SELECT DATE(BLOCK_TIMESTAMP) AS dt, COUNT(*) AS cnt
  FROM PC_DBT_DB.PROD.FACT_PLASMA_TOKEN_TRANSFERS
  WHERE CONTRACT_ADDRESS = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
    AND BLOCK_TIMESTAMP >= '2026-01-28' AND BLOCK_TIMESTAMP < '2026-02-16'
  GROUP BY dt
),
transfers AS (
  SELECT DATE(BLOCK_TIMESTAMP) AS dt, COUNT(*) AS cnt
  FROM PC_DBT_DB.PROD.FACT_PLASMA_TRANSFERS
  WHERE CONTRACT_ADDRESS = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
    AND BLOCK_TIMESTAMP >= '2026-01-28' AND BLOCK_TIMESTAMP < '2026-02-16'
  GROUP BY dt
),
standard AS (
  SELECT DATE_DAY AS dt, COUNT(*) AS cnt
  FROM PC_DBT_DB.PROD.FACT_PLASMA_TRANSFERS_STANDARD_8D737A18
  WHERE CONTRACT_ADDRESS = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
    AND DATE_DAY BETWEEN '2026-01-28' AND '2026-02-15'
  GROUP BY DATE_DAY
),
iceberg AS (
  SELECT DATE_DAY AS dt, COUNT(*) AS cnt
  FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1."plasma"
    ."fact_plasma_transfers_standard_8d737a18"
  WHERE CONTRACT_ADDRESS = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
    AND DATE_DAY BETWEEN '2026-01-28' AND '2026-02-15'
  GROUP BY DATE_DAY
),
stablecoin_standard AS (
  SELECT DATE_DAY AS dt, COUNT(*) AS cnt
  FROM PC_DBT_DB.PROD.FACT_PLASMA_STABLECOIN_TRANSFERS_STANDARD_8D737A18
  WHERE ASSET_ID = 'eip155:9745:b8ce59fc3717ada4c02eadf9682a9e934f625ebb'
    AND DATE_DAY BETWEEN '2026-01-28' AND '2026-02-15'
  GROUP BY DATE_DAY
),
stablecoin_iceberg AS (
  SELECT DATE_DAY AS dt, COUNT(*) AS cnt
  FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1."plasma"
    ."fact_plasma_stablecoin_transfers_standard_8d737a18"
  WHERE ASSET_ID = 'eip155:9745:b8ce59fc3717ada4c02eadf9682a9e934f625ebb'
    AND DATE_DAY BETWEEN '2026-01-28' AND '2026-02-15'
  GROUP BY DATE_DAY
)
SELECT
  COALESCE(tt.dt, tr.dt, s.dt, i.dt, ss.dt, si.dt) AS date_day,

  -- Row counts at each layer
  tt.cnt  AS L1_token_xfers,
  tr.cnt  AS L2_transfers,
  s.cnt   AS L3_standard,
  i.cnt   AS L4_iceberg,
  ss.cnt  AS L3b_stablecoin_std,
  si.cnt  AS L4b_stablecoin_ice,

  -- Deltas between layers (positive = upstream has more = downstream is behind)
  COALESCE(tt.cnt,0) - COALESCE(tr.cnt,0) AS gap_L1_L2,
  COALESCE(tr.cnt,0) - COALESCE(s.cnt,0)  AS gap_L2_L3,
  COALESCE(s.cnt,0)  - COALESCE(i.cnt,0)  AS gap_L3_L4,
  COALESCE(tr.cnt,0) - COALESCE(ss.cnt,0) AS gap_L2_L3b,
  COALESCE(ss.cnt,0) - COALESCE(si.cnt,0) AS gap_L3b_L4b,

  -- Cross-sibling delta
  COALESCE(s.cnt,0)  - COALESCE(ss.cnt,0) AS gap_std_vs_stablecoin

FROM token_transfers tt
FULL OUTER JOIN transfers tr ON tt.dt = tr.dt
FULL OUTER JOIN standard s ON COALESCE(tt.dt, tr.dt) = s.dt
FULL OUTER JOIN iceberg i ON COALESCE(tt.dt, tr.dt, s.dt) = i.dt
FULL OUTER JOIN stablecoin_standard ss ON COALESCE(tt.dt, tr.dt, s.dt, i.dt) = ss.dt
FULL OUTER JOIN stablecoin_iceberg si ON COALESCE(tt.dt, tr.dt, s.dt, i.dt, ss.dt) = si.dt
ORDER BY date_day;
```

**How to read the results:**
- **`gap_L1_L2`** > 0: `fact_{chain}_transfers` is behind `token_transfers`. The `transfers()` macro's forward-only incremental didn't backfill.
- **`gap_L2_L3`** > 0: `_transfers_standard` is behind its upstream. Needs `--full-refresh`.
- **`gap_L3_L4`** > 0: Iceberg sync is lagging for the transfers branch. Need a manual backfill with extended lookback.
- **`gap_L2_L3b`** > 0: `_stablecoin_transfers_standard` is behind its upstream.
- **`gap_L3b_L4b`** > 0: Iceberg sync is lagging for the stablecoin branch.
- **`gap_std_vs_stablecoin`**: Cross-sibling check — should be 0 for the same contract. Non-zero means one branch was refreshed but the other wasn't (this is exactly what happened in the Feb 2026 Plasma incident).
- **All zeros across all gap columns:** Pipeline is fully healthy for this contract and date range.

**Note on timestamp vs date:** The upstream CTEs (L1, L2) use `BLOCK_TIMESTAMP >= ... AND BLOCK_TIMESTAMP < ...` (exclusive upper bound) to avoid the midnight truncation gotcha (see [Section 10.1](#101-timestamp-vs-date-between-boundary)). The downstream CTEs use `DATE_DAY BETWEEN` which is safe because `DATE_DAY` is already a date column.

### 7.3 Snowflake vs Iceberg Surface Comparison (All Tables)

Generic cross-surface check. Run for each of the 16 tables.

```sql
-- DIAGNOSTIC-3: Snowflake prod vs Iceberg row count comparison
-- Replace {TABLE_UPPER}, {SCHEMA_LOWER}, {TABLE_LOWER}, {DATE_COL} per table
WITH snowflake AS (
  SELECT {DATE_COL} AS dt, COUNT(*) AS cnt
  FROM PC_DBT_DB.PROD.{TABLE_UPPER}
  WHERE {DATE_COL} BETWEEN '2026-01-28' AND '2026-02-15'
  GROUP BY {DATE_COL}
),
iceberg AS (
  SELECT {DATE_COL} AS dt, COUNT(*) AS cnt
  FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1."{SCHEMA_LOWER}"."{TABLE_LOWER}"
  WHERE {DATE_COL} BETWEEN '2026-01-28' AND '2026-02-15'
  GROUP BY {DATE_COL}
)
SELECT
  COALESCE(s.dt, i.dt) AS dt,
  s.cnt AS snowflake_count,
  i.cnt AS iceberg_count,
  COALESCE(s.cnt,0) - COALESCE(i.cnt,0) AS gap
FROM snowflake s
FULL OUTER JOIN iceberg i ON s.dt = i.dt
ORDER BY dt
LIMIT 50;
```

**Template variables for each table:**

| Table | `{TABLE_UPPER}` | `{SCHEMA_LOWER}` | `{TABLE_LOWER}` | `{DATE_COL}` |
|-------|------------------|-------------------|-------------------|---------------|
| Plasma transfers | `FACT_PLASMA_TRANSFERS_STANDARD_8D737A18` | `plasma` | `fact_plasma_transfers_standard_8d737a18` | `DATE_DAY` |
| Plasma stablecoin | `FACT_PLASMA_STABLECOIN_TRANSFERS_STANDARD_8D737A18` | `plasma` | `fact_plasma_stablecoin_transfers_standard_8d737a18` | `DATE_DAY` |
| Aptos transfers | `FACT_APTOS_TRANSFERS_STANDARD_8D737A18` | `aptos` | `fact_aptos_transfers_standard_8d737a18` | `DATE_DAY` |
| Aptos stablecoin | `FACT_APTOS_STABLECOIN_WITHDRAW_DEPOSIT_TRANSFERS_8D737A18` | `aptos` | `fact_aptos_stablecoin_withdraw_deposit_transfers_8d737a18` | `DATE_DAY` |
| Celo transfers | `FACT_CELO_TRANSFERS_STANDARD_8D737A18` | `celo` | `fact_celo_transfers_standard_8d737a18` | `DATE_DAY` |
| Celo stablecoin | `FACT_CELO_STABLECOIN_TRANSFERS_STANDARD_8D737A18` | `celo` | `fact_celo_stablecoin_transfers_standard_8d737a18` | `DATE_DAY` |
| HyperEVM transfers | `FACT_HYPEREVM_TRANSFERS_STANDARD_8D737A18` | `hyperevm` | `fact_hyperevm_transfers_standard_8d737a18` | `DATE_DAY` |
| HyperEVM stablecoin | `FACT_HYPEREVM_STABLECOIN_TRANSFERS_STANDARD_8D737A18` | `hyperevm` | `fact_hyperevm_stablecoin_transfers_standard_8d737a18` | `DATE_DAY` |
| Kaia transfers | `FACT_KAIA_TRANSFERS_STANDARD_8D737A18` | `kaia` | `fact_kaia_transfers_standard_8d737a18` | `DATE_DAY` |
| Kaia stablecoin | `FACT_KAIA_STABLECOIN_TRANSFERS_STANDARD_8D737A18` | `kaia` | `fact_kaia_stablecoin_transfers_standard_8d737a18` | `DATE_DAY` |
| Symbol chain | `AGG_DAILY_STABLECOIN_BREAKDOWN_SYMBOL_CHAIN_STANDARD_8D737A18` | `tether` | `agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18` | `DATE_DAY` |
| Bridge supply | `AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18` | `tether` | `agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18` | `DATE` |
| Binance bridge | `AGG_DAILY_STABLECOIN_BREAKDOWN_BINANCE_BRIDGE_STANDARD_8D737A18` | `tether` | `agg_daily_stablecoin_breakdown_binance_bridge_standard_8d737a18` | `DATE` |
| DEX quote | `DEXS_QUOTE_ASSETS` | `tether` | `dexs_quote_assets` | `DATE_DAY` |
| Perp quote | `PERP_QUOTE_ASSETS` | `tether` | `perp_quote_assets` | `DATE_DAY` |

### 7.4 Table Freshness Dashboard

Quick health check across all `_standard_8d737a18` tables.

```sql
-- DIAGNOSTIC-4: Freshness of all Tether delivery tables
SELECT
  table_name,
  row_count,
  last_altered,
  DATEDIFF('hour', last_altered, CURRENT_TIMESTAMP()) AS hours_since_update,
  CASE
    WHEN DATEDIFF('hour', last_altered, CURRENT_TIMESTAMP()) > 48 THEN 'STALE'
    WHEN DATEDIFF('hour', last_altered, CURRENT_TIMESTAMP()) > 24 THEN 'WARNING'
    ELSE 'OK'
  END AS status
FROM PC_DBT_DB.INFORMATION_SCHEMA.TABLES
WHERE table_schema = 'PROD'
  AND (
    table_name LIKE '%STANDARD_8D737A18'
    OR table_name IN ('DEXS_QUOTE_ASSETS', 'PERP_QUOTE_ASSETS', 'MINIPAY_REGISTERED_ADDRESSES')
  )
ORDER BY hours_since_update DESC
LIMIT 30;
```

### 7.5 Bridge Supply Value Continuity Check

Detects the kind of regression seen in Feb 2026, where component values (`native_usd`, `bridged_usd`, `not_issued_usd`) had sudden cliffs.

```sql
-- DIAGNOSTIC-5: Bridge supply day-over-day change detection
-- Look for days where any component changes by >20% (cliff detection)
WITH daily AS (
  SELECT
    date,
    chain_name,
    asset_symbol,
    native_usd,
    bridged_usd,
    not_issued_usd,
    net_circulation_usd,
    LAG(native_usd) OVER (PARTITION BY chain_name, asset_symbol ORDER BY date) AS prev_native,
    LAG(bridged_usd) OVER (PARTITION BY chain_name, asset_symbol ORDER BY date) AS prev_bridged,
    LAG(not_issued_usd) OVER (PARTITION BY chain_name, asset_symbol ORDER BY date) AS prev_not_issued
  FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
  WHERE date >= DATEADD('day', -30, CURRENT_DATE())
    AND asset_symbol IN ('USDT', 'USDC')  -- Focus on major stablecoins
)
SELECT
  date,
  chain_name,
  asset_symbol,
  native_usd,
  prev_native,
  ROUND(100.0 * (native_usd - prev_native) / NULLIF(prev_native, 0), 2) AS native_change_pct,
  bridged_usd,
  prev_bridged,
  ROUND(100.0 * (bridged_usd - prev_bridged) / NULLIF(prev_bridged, 0), 2) AS bridged_change_pct
FROM daily
WHERE ABS(native_usd - COALESCE(prev_native, native_usd)) / NULLIF(ABS(prev_native), 0) > 0.20
   OR ABS(bridged_usd - COALESCE(prev_bridged, bridged_usd)) / NULLIF(ABS(prev_bridged), 0) > 0.20
ORDER BY date DESC
LIMIT 30;
```

### 7.6 Full Audit: All 16 Tables at Once

For when you need to run a comprehensive check across all synced tables (e.g., after a backfill or before a Tether meeting).

```sql
-- DIAGNOSTIC-6: Aggregate cross-surface check for ALL Databricks share tables
-- Run each pair separately and UNION the results
-- This is the query pattern used in the Feb 2026 incident verification

-- Transfer tables (use DATE_DAY)
SELECT 'plasma.transfers' AS table_name,
  (SELECT COUNT(*) FROM PC_DBT_DB.PROD.FACT_PLASMA_TRANSFERS_STANDARD_8D737A18
   WHERE DATE_DAY BETWEEN '2026-01-28' AND '2026-02-15') AS snowflake_count,
  (SELECT COUNT(*) FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1."plasma"."fact_plasma_transfers_standard_8d737a18"
   WHERE DATE_DAY BETWEEN '2026-01-28' AND '2026-02-15') AS iceberg_count

UNION ALL

SELECT 'plasma.stablecoin_transfers',
  (SELECT COUNT(*) FROM PC_DBT_DB.PROD.FACT_PLASMA_STABLECOIN_TRANSFERS_STANDARD_8D737A18
   WHERE DATE_DAY BETWEEN '2026-01-28' AND '2026-02-15'),
  (SELECT COUNT(*) FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1."plasma"."fact_plasma_stablecoin_transfers_standard_8d737a18"
   WHERE DATE_DAY BETWEEN '2026-01-28' AND '2026-02-15')

-- ... repeat for all 16 tables (see Section 2 for the full list)
-- Full query is long; adapt from the template above
;
```

---

## 8. Elementary Test Recommendations

[Elementary](https://docs.elementary-data.com/) provides anomaly detection tests that run as part of `dbt test`. These are the recommended tests for the Tether delivery suite, organized by priority.

### 8.1 Priority 1: Volume Anomaly (Catches Historical Gaps)

This is the single most important test. It would have caught the Plasma incident on Feb 3 (row count dropped from ~121K to ~2.8K).

```yaml
# Apply to ALL 10 transfer tables + 2 balance tables
# Example: _test_fact_plasma_transfers_standard_8d737a18.yml
models:
  - name: fact_plasma_transfers_standard_8d737a18
    tests:
      # Overall row count anomaly detection
      - elementary.volume_anomaly:
          timestamp_column: date_day
          where: "date_day >= DATEADD('day', -14, CURRENT_DATE())"
          sensitivity: 3  # standard deviations from rolling baseline
          config:
            severity: warn
            tags: ["stakeholder:tether", "external_facing", "elementary"]

      # USDT0-specific volume anomaly (high-value asset)
      - elementary.volume_anomaly:
          timestamp_column: date_day
          where: "date_day >= DATEADD('day', -14, CURRENT_DATE()) AND contract_address = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'"
          sensitivity: 3
          config:
            severity: error
            tags: ["stakeholder:tether", "external_facing", "elementary"]
```

**Apply to these models:**
- `fact_plasma_transfers_standard_8d737a18`
- `fact_plasma_stablecoin_transfers_standard_8d737a18`
- `fact_aptos_transfers_standard_8d737a18`
- `fact_aptos_stablecoin_withdraw_deposit_transfers_8d737a18`
- `fact_celo_transfers_standard_8d737a18`
- `fact_celo_stablecoin_transfers_standard_8d737a18`
- `fact_hyperevm_transfers_standard_8d737a18`
- `fact_hyperevm_stablecoin_transfers_standard_8d737a18`
- `fact_kaia_transfers_standard_8d737a18`
- `fact_kaia_stablecoin_transfers_standard_8d737a18`
- `agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18` (gold)
- `agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18` (gold)

### 8.2 Priority 2: Freshness Anomaly (Catches Stale Tables)

Detects when a table hasn't received new data in an unexpected amount of time.

```yaml
models:
  - name: fact_plasma_transfers_standard_8d737a18
    tests:
      - elementary.freshness_anomaly:
          timestamp_column: date_day
          config:
            severity: error
            tags: ["stakeholder:tether", "external_facing", "elementary"]
```

**Apply to all 16 models.**

### 8.3 Priority 3: Schema Changes (Catches Column Drift)

Detects if columns are added, removed, or change type. Important because the Iceberg CTAS creates tables with a fixed schema — schema drift in Snowflake could cause sync failures.

```yaml
models:
  - name: fact_plasma_transfers_standard_8d737a18
    tests:
      - elementary.schema_changes:
          config:
            severity: warn
            tags: ["stakeholder:tether", "external_facing", "elementary"]
```

**Apply to all 16 models.**

### 8.4 Priority 4: Column Anomalies (Catches Value Regressions)

For the bridge supply table specifically, monitor the component columns for sudden changes.

```yaml
models:
  - name: agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18
    tests:
      # Detect sudden spikes in NULL rates
      - elementary.column_anomalies:
          column_name: native_usd
          tests: ["null_rate", "zero_rate"]
          where: "date >= DATEADD('day', -14, CURRENT_DATE())"
          config:
            severity: error
            tags: ["stakeholder:tether", "elementary"]

      - elementary.column_anomalies:
          column_name: bridged_usd
          tests: ["null_rate", "zero_rate"]
          where: "date >= DATEADD('day', -14, CURRENT_DATE())"
          config:
            severity: error
            tags: ["stakeholder:tether", "elementary"]

      - elementary.column_anomalies:
          column_name: not_issued_usd
          tests: ["null_rate", "zero_rate"]
          where: "date >= DATEADD('day', -14, CURRENT_DATE())"
          config:
            severity: error
            tags: ["stakeholder:tether", "elementary"]
```

### 8.5 Bridge Supply Value Assertions

Hardcoded value assertions based on known business rules. These complement the statistical anomaly tests.

```yaml
models:
  - name: agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18
    tests:
      # native_usd must be non-negative
      - dbt_utils.expression_is_true:
          expression: "native_usd >= 0"
          config:
            where: "date = CURRENT_DATE - 1"
            severity: error

      # bridged_usd should be negative for native chains (ETH, TRON)
      - dbt_utils.expression_is_true:
          expression: "bridged_usd <= 0"
          config:
            where: "date = CURRENT_DATE - 1 AND chain_name IN ('ethereum', 'tron')"
            severity: warn

      # Accounting identity: net_circulation = native - not_issued + bridged
      - dbt_utils.expression_is_true:
          expression: "ABS(net_circulation_usd - (native_usd - not_issued_usd + bridged_usd)) < 1"
          config:
            where: "date = CURRENT_DATE - 1"
            severity: error
```

---

## 9. Custom Generic Test Proposals

These tests fill gaps that Elementary's built-in tests don't cover. They should live in `macros/tests/generic/` or `tests/generic/`.

### 9.1 Sibling Row Count Consistency

The test that would have directly caught the Feb 2026 Plasma incident. Compares a transfer table against its stablecoin sibling for shared contracts.

```sql
-- File: macros/tests/generic/sibling_row_count_consistency.sql
{% test sibling_row_count_consistency(model, sibling_model, date_column, tolerance_pct=20) %}
{#
  Compares daily row counts between two sibling models that share common upstream data.
  Fails if the model has fewer rows than the sibling by more than tolerance_pct% on any day.

  The general _transfers_standard table should always have >= rows compared to
  _stablecoin_transfers_standard for any given contract, because transfers includes
  native transfers and all token transfers (not just stablecoins).

  Usage:
    - sibling_row_count_consistency:
        sibling_model: fact_plasma_stablecoin_transfers_standard_8d737a18
        date_column: date_day
        tolerance_pct: 20
#}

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
-- Fail if the general transfers table has FEWER rows than the stablecoin table
-- (it should always have more, since it includes non-stablecoin transfers)
-- Also fail if the model has data but sibling doesn't (or vice versa)
select *
from comparison
where model_count < sibling_count * (1 - {{ tolerance_pct }} / 100.0)
   or model_count is null  -- sibling has data but model doesn't

{% endtest %}
```

**Usage for all 5 chain pairs:**

```yaml
# Plasma
models:
  - name: fact_plasma_transfers_standard_8d737a18
    tests:
      - sibling_row_count_consistency:
          sibling_model: fact_plasma_stablecoin_transfers_standard_8d737a18
          date_column: date_day

# Celo
  - name: fact_celo_transfers_standard_8d737a18
    tests:
      - sibling_row_count_consistency:
          sibling_model: fact_celo_stablecoin_transfers_standard_8d737a18
          date_column: date_day

# HyperEVM
  - name: fact_hyperevm_transfers_standard_8d737a18
    tests:
      - sibling_row_count_consistency:
          sibling_model: fact_hyperevm_stablecoin_transfers_standard_8d737a18
          date_column: date_day

# Kaia
  - name: fact_kaia_transfers_standard_8d737a18
    tests:
      - sibling_row_count_consistency:
          sibling_model: fact_kaia_stablecoin_transfers_standard_8d737a18
          date_column: date_day

# Aptos (different sibling name)
  - name: fact_aptos_transfers_standard_8d737a18
    tests:
      - sibling_row_count_consistency:
          sibling_model: fact_aptos_stablecoin_withdraw_deposit_transfers_8d737a18
          date_column: date_day
```

### 9.2 Upstream-Downstream Row Count Consistency

Detects when a downstream incremental model falls behind its upstream source. Useful for catching stale incrementals that missed a backfill.

```sql
-- File: macros/tests/generic/upstream_row_count_consistency.sql
{% test upstream_row_count_consistency(model, upstream_model, date_column, upstream_date_expr, tolerance_pct=5) %}
{#
  Compares row counts between a downstream model and its upstream source.
  Fails if the downstream has significantly fewer rows for any day.

  Usage:
    - upstream_row_count_consistency:
        upstream_model: fact_plasma_transfers
        date_column: date_day
        upstream_date_expr: "DATE(block_timestamp)"
        tolerance_pct: 5
#}

with downstream as (
  select {{ date_column }} as dt, count(*) as cnt
  from {{ model }}
  where {{ date_column }} >= dateadd('day', -14, current_date())
  group by {{ date_column }}
),
upstream as (
  select {{ upstream_date_expr }} as dt, count(*) as cnt
  from {{ ref(upstream_model) }}
  where {{ upstream_date_expr }} >= dateadd('day', -14, current_date())
    and {{ upstream_date_expr }} < current_date()
  group by {{ upstream_date_expr }}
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

### 9.3 Iceberg Row Count Sync

Detects when Iceberg tables have diverged from Snowflake. This only works if the Iceberg catalog is queryable from Snowflake (which it is in our setup).

```sql
-- File: macros/tests/generic/iceberg_row_count_sync.sql
{% test iceberg_row_count_sync(model, iceberg_database, iceberg_schema, iceberg_table, date_column, tolerance_pct=1) %}
{#
  Compares daily row counts between a Snowflake production table and its Iceberg counterpart.
  Fails if any day shows divergence greater than tolerance_pct%.

  Usage:
    - iceberg_row_count_sync:
        iceberg_database: ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1
        iceberg_schema: plasma
        iceberg_table: fact_plasma_transfers_standard_8d737a18
        date_column: date_day
        tolerance_pct: 1
#}

with snowflake as (
  select {{ date_column }} as dt, count(*) as cnt
  from {{ model }}
  where {{ date_column }} >= dateadd('day', -7, current_date())
  group by {{ date_column }}
),
iceberg as (
  select {{ date_column }} as dt, count(*) as cnt
  from {{ iceberg_database }}."{{ iceberg_schema }}"."{{ iceberg_table }}"
  where {{ date_column }} >= dateadd('day', -7, current_date())
  group by {{ date_column }}
)
select
  coalesce(s.dt, i.dt) as dt,
  s.cnt as snowflake_count,
  i.cnt as iceberg_count,
  abs(coalesce(s.cnt,0) - coalesce(i.cnt,0)) as gap
from snowflake s
full outer join iceberg i on s.dt = i.dt
where abs(coalesce(s.cnt,0) - coalesce(i.cnt,0)) > coalesce(s.cnt,0) * {{ tolerance_pct }} / 100.0

{% endtest %}
```

---

## 10. Gotchas & Observations

### 10.1 Timestamp vs Date BETWEEN Boundary

When comparing timestamp-based upstream tables against date-based downstream tables, the `BETWEEN` clause has a gotcha:

```sql
-- BAD: Misses 99.99% of the last day
WHERE BLOCK_TIMESTAMP BETWEEN '2026-01-28' AND '2026-02-12'
-- '2026-02-12' is cast to 2026-02-12 00:00:00.000
-- Only includes rows at exactly midnight on Feb 12

-- GOOD: Use exclusive upper bound
WHERE BLOCK_TIMESTAMP >= '2026-01-28' AND BLOCK_TIMESTAMP < '2026-02-13'
```

This only affects the **upper bound** date. All earlier dates get their full 24 hours. During the Plasma incident investigation, this caused a misleading `-95,635` gap on Feb 12 that was a query artifact, not a real data issue.

**Rule of thumb:** When the upstream uses `BLOCK_TIMESTAMP` (timestamp) and the downstream uses `DATE_DAY` (date), always use `>= / <` with the upstream and `BETWEEN` with the downstream.

### 10.2 Symbol Mapping Divergence Between Siblings

The `_transfers_standard` and `_stablecoin_transfers_standard` tables map the same contract to different symbols:

| Table | Symbol Source | USDT0 Symbol |
|-------|-------------|-------------|
| `fact_plasma_transfers_standard_8d737a18` | `dim_coingecko_token_map` (LEFT JOIN) | `usdt0` |
| `fact_plasma_stablecoin_transfers_standard_8d737a18` | `fact_plasma_stablecoin_contracts` (via macro) | `USDT` |

**Implication:** Never use `asset_symbol` to join between these two tables. Always join on `contract_address` or `asset_id` (see below).

**Column schema also diverges:** The sibling tables don't even have the same columns:

| Column | `_transfers_standard` | `_stablecoin_transfers_standard` |
|--------|-----------------------|----------------------------------|
| `CONTRACT_ADDRESS` | Yes (`0x...` format) | **No** |
| `ASSET_ID` | Yes (`eip155:{chain_id}:{addr_no_0x}`) | Yes (same format) |
| `ASSET_SYMBOL` | Yes (from coingecko: `usdt0`) | Yes (from contracts: `USDT`) |
| `AMOUNT_ASSET_RAW` | Yes | **No** |
| `AMOUNT_ASSET_USD` | Yes | **No** |
| `PRICE` | Yes | **No** |
| `IS_MINT` / `IS_BURN` | **No** | Yes |
| `INFLOW` / `TRANSFER_VOLUME` | **No** | Yes |

**When writing cross-sibling queries**, use `ASSET_ID` — it exists in both tables with the same format. If you need `CONTRACT_ADDRESS` on the stablecoin side, extract it from `ASSET_ID`:
```sql
-- Extract contract address from asset_id
-- 'eip155:9745:b8ce59fc...' → '0xb8ce59fc...'
'0x' || SPLIT_PART(ASSET_ID, ':', 3) AS contract_address
```

### 10.3 Native Transfers in `_transfers_standard`

The `_transfers_standard` table includes native token transfers (gas payments, ETH/native transfers) while `_stablecoin_transfers_standard` does not. These native transfers use the contract address `eip155:{chain_id}:native` (e.g., `eip155:9745:native` for Plasma).

This means the total row count in `_transfers_standard` will always be >= `_stablecoin_transfers_standard`. The `sibling_row_count_consistency` test accounts for this — it only fails when `_transfers_standard` has *fewer* rows, which would indicate a gap.

### 10.4 Incremental Lookback Windows

Each model has a different lookback window for incremental runs. This matters when considering how quickly a gap can self-heal:

| Model Pattern | Lookback |
|--------------|----------|
| `fact_{chain}_transfers` (macro) | Forward-only: `MAX(block_timestamp)` — **cannot self-heal** |
| `fact_{chain}_transfers_standard_8d737a18` | 3-day lookback: `DATEADD('day', -3, MAX(transaction_timestamp))` |
| `fact_{chain}_stablecoin_transfers_standard_8d737a18` | 3-day lookback (same as above, via macro) |
| `agg_*_standard_8d737a18_silver` | 3-10 day lookback (varies) |
| `agg_*_standard_8d737a18` (gold) | 3-day lookback |
| Iceberg sync (weekday) | 1-day lookback |
| Iceberg sync (Sunday) | 7-day lookback |

**Key observation:** If a gap is introduced on Day 0, the `_standard` tables can self-heal within 3 days of their upstream being fixed. But if the upstream itself uses forward-only incremental (like `fact_{chain}_transfers`), it will **never** self-heal — it requires a manual `--full-refresh`.

### 10.5 Minipay Sync Is Broken

`minipay_registered_addresses` uses `incremental_key="TO_TIMESTAMP_NTZ(0)"` in its Databricks share config. This evaluates to `1970-01-01 00:00:00` which is always less than the merge cutoff, so:

```sql
DELETE FROM iceberg WHERE TO_TIMESTAMP_NTZ(0) >= '2026-02-22'  →  deletes NOTHING
INSERT INTO iceberg SELECT * WHERE TO_TIMESTAMP_NTZ(0) >= '2026-02-22'  →  inserts NOTHING
```

The table was populated once at CTAS time and never synced again. As of Feb 23, 2026:
- Iceberg has 249K extra rows (stale duplicates from CTAS)
- Iceberg is missing 514K distinct accounts added since CTAS

**Fix:** Either (a) give the table a real incremental key column, or (b) change the sync pattern for this table to TRUNCATE+INSERT on every run.

### 10.6 The `latest_day_complete` Test Has Blind Spots

The existing `latest_day_complete` generic test checks that all `(chain_name, asset_symbol)` pairs that appeared in the last 14 days also appear on the latest day. It **will not catch**:

- Historical gaps where the latest day is fine
- Row count drops (100K → 2K still passes if the pair exists)
- Value regressions (wrong values, not missing rows)
- Iceberg-specific issues (test runs against Snowflake only)

It **will catch**:
- A chain or asset completely dropping off the latest day
- New assets that appear mid-window and then disappear

### 10.7 dbt_project.yml Tags for External-Facing Models

Consider tagging all Tether delivery models in `dbt_project.yml` for CI/CD awareness:

```yaml
models:
  staging:
    standard_8d737a18:
      +tags: ["stakeholder:tether", "external_facing"]
```

This enables:
- CI checks that require additional review for PRs modifying external-facing models
- Dagster sensors that apply stricter SLAs to these models
- Elementary alert routing to the appropriate Slack channel

### 10.8 The Date Column Name Is Not Consistent

Some models use `date_day`, others use `date`:

| Column Name | Used By |
|-------------|---------|
| `date_day` | All `_transfers_standard` models, `symbol_chain` agg, `dexs_quote_assets`, `perp_quote_assets` |
| `date` | `bridge_supply` agg, `binance_bridge` agg |

This affects both test configuration and diagnostic queries. Always check the schema before writing queries.

---

## Appendix A: Implementation Checklist

Prioritized checklist for deploying tests. Work through in order.

### Phase 1: Quick Wins (Day 1-2)

- [ ] Add `elementary.volume_anomaly` to all 10 transfer tables
- [ ] Add `elementary.freshness_anomaly` to all 16 tables
- [ ] Add `elementary.schema_changes` to all 16 tables
- [ ] Add `dbt_utils.expression_is_true` assertions to bridge supply gold table

### Phase 2: Custom Tests (Week 1)

- [ ] Implement `sibling_row_count_consistency` generic test macro
- [ ] Apply to all 5 chain pairs
- [ ] Implement `upstream_row_count_consistency` generic test macro
- [ ] Apply to critical chains (Plasma, Aptos at minimum)

### Phase 3: Cross-Surface (Week 2)

- [ ] Implement `iceberg_row_count_sync` generic test macro (or Dagster sensor)
- [ ] Apply to all 16 tables
- [ ] Fix `minipay_registered_addresses` sync

### Phase 4: Monitoring (Week 3-4)

- [ ] Configure Elementary dashboard
- [ ] Set up Slack alerts for `external_facing` tagged test failures
- [ ] Tag all models in `dbt_project.yml`
- [ ] Document runbook for manual Iceberg backfill

---

## Appendix B: Model Source Code Quick Reference

For convenience when writing tests. Shows the file path and key characteristics of each model.

| Model | File | Upstream ref() | Incremental Lookback | Warehouse |
|-------|------|----------------|---------------------|-----------|
| `fact_plasma_transfers_standard_8d737a18` | `models/staging/standard_8d737a18/fact_plasma_transfers_standard_8d737a18.sql` | `fact_plasma_transfers`, `chain_agnostic_ids`, `dim_coingecko_token_map` | 3 days | `STANDARD_8D737A18` |
| `fact_plasma_stablecoin_transfers_standard_8d737a18` | `models/staging/standard_8d737a18/fact_plasma_stablecoin_transfers_standard_8d737a18.sql` | `fact_plasma_stablecoin_transfers` (via macro), `fact_plasma_transactions` | 3 days | `PLASMA` |
| `fact_aptos_transfers_standard_8d737a18` | `models/staging/standard_8d737a18/fact_aptos_transfers_standard_8d737a18.sql` | `APTOS_FLIPSIDE.CORE.FACT_TRANSFERS`, `APTOS_FLIPSIDE.CORE.FACT_TRANSACTIONS` (sources, not refs) | 3 days | `APTOS_LG` |
| `fact_aptos_stablecoin_withdraw_deposit_transfers_8d737a18` | `models/staging/standard_8d737a18/fact_aptos_stablecoin_withdraw_deposit_transfers_8d737a18.sql` | `fact_aptos_stablecoin_transfers` (via macro) | 3 days | — |
| `agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18` | `models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18.sql` | `agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18_silver` | 3 days | `STANDARD_8D737A18` |
| `agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18` | `models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18.sql` | `agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver` | 3 days | `STANDARD_8D737A18` |
| `agg_daily_stablecoin_breakdown_binance_bridge_standard_8d737a18` | `models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_binance_bridge_standard_8d737a18.sql` | `fact_ethereum_stablecoin_balances`, `fact_tron_stablecoin_balances` | 3 days | `STANDARD_8D737A18` |
| `dexs_quote_assets` | `models/staging/standard_8d737a18/dexs_quote_assets.sql` | 5 Flipside `ez_dex_swaps` sources, `fact_pumpswap_trades`, `fact_pumpfun_trades_full_history` | 3 days | `STANDARD_8D737A18` |
| `perp_quote_assets` | `models/staging/standard_8d737a18/perp_quote_assets.sql` | `fact_hyperliquid_perp_trades` | 3 days | `STANDARD_8D737A18` |
| `minipay_registered_addresses` | (not in standard_8d737a18 directory) | — | — | — |

---

*Last updated: 2026-02-23. For the incident that motivated this guide, see `plasma_transfers_standard_data_gap_incident.md`.*
