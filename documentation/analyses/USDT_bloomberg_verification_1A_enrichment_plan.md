# 1A: Enrichment Plan -- Validating Bloomberg Claims Against All Three Data Surfaces

**Date:** 2026-02-20
**Companion to:** `USDT_bloomberg_data_point_verification.md`
**Purpose:** Step-by-step guide to run every proof query, capture actual numbers, and document discrepancies across our three data surfaces: (1) Snowflake prod (frontend), (2) Tether's Snowflake tables (warehouse), and (3) Tether's Databricks Iceberg tables (what they actually see).
**Approach:** Phased execution with go/no-go gates. Each phase must complete before the next begins.

---

## Orientation: The Three Data Surfaces

Every claim must be validated against **three distinct surfaces**. These are not the same thing -- they can diverge due to pipeline lag, the bridge supply regression, or Iceberg sync failures.

| Surface | Location | What It Represents | Freshness |
|---------|----------|-------------------|-----------|
| **S1: Snowflake Prod (Frontend)** | `PC_DBT_DB.PROD.*` | What Artemis shows on artemis.xyz and sent to Bloomberg | Real-time (dbt pipeline, ~daily) |
| **S2: Tether Snowflake (Warehouse)** | `PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_*_STANDARD_8D737A18` | Snowflake-side source tables that FEED the Databricks sync | Real-time (dbt pipeline, ~daily) |
| **S3: Tether Databricks Iceberg** | `ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1.tether.*` | What Tether ACTUALLY SEES in their Databricks workspace | Lagged (synced every 4 hours via Dagster DELETE+INSERT) |

**S1 and S2 share the same upstream source** (`agg_daily_stablecoin_breakdown_with_labels_silver`) so they should agree. S3 is a copy of S2, synced periodically -- it can lag or diverge if the sync job fails.

```
S1: PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_SYMBOL_CHAIN
        ^
        |
  agg_daily_stablecoin_breakdown_with_labels_silver  (single source of truth)
        |
        v
S2: PC_DBT_DB.PROD.AGG_DAILY_..._STANDARD_8D737A18
        |
        | (Dagster sync every 4 hours, DELETE+INSERT)
        v
S3: ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1.tether.*
```

---

## Phase 0: Pre-Flight Checks

**Goal:** Confirm tooling, credentials, and access before running any proof queries.
**Time estimate:** 15 minutes
**Gate:** All checks pass.

### 0.1 Snowflake Access

```bash
# Verify SnowSQL is available and credentials work
/Applications/SnowSQL.app/Contents/MacOS/snowsql -q "SELECT CURRENT_USER(), CURRENT_ROLE(), CURRENT_WAREHOUSE() LIMIT 1;"
```

**Accept if:** Returns a valid user/role/warehouse.
**Reject if:** Authentication error or timeout. Fix credentials before proceeding.

### 0.2 Warehouse Availability

```sql
-- Verify the STANDARD_8D737A18 warehouse exists and is accessible
-- (This is the warehouse used by Tether-specific models)
SHOW WAREHOUSES LIKE 'STANDARD_8D737A18';
SHOW WAREHOUSES LIKE 'ANALYTICS%';
```

**Accept if:** Both warehouses are listed and status = 'STARTED' or 'SUSPENDED' (auto-resume).
**Reject if:** Warehouse missing or insufficient privileges. Escalate to infra.

### 0.3 Iceberg Table Access

```sql
-- Verify we can query the Iceberg catalog (this is what Tether sees)
SELECT COUNT(*)
FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1.tether.agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18
WHERE date_day = '2026-02-18'
LIMIT 1;
```

**Accept if:** Returns a count > 0.
**Reject if:** Table not found, permission denied, or 0 rows. This means:
- The Iceberg catalog may not be mounted in our Snowflake account (check external volume config)
- OR we need to query via Databricks directly (ask Alex Kan for access)
- OR we query S2 (the Snowflake source) as a proxy and note that S3 was not directly validated

**FALLBACK:** If S3 is not queryable from Snowflake, document this limitation and validate S2 instead. Add a recommendation in 1B to establish a direct validation path for S3.

### 0.4 Dagster Sync Job Health

Check the Databricks sync job status before we start -- if it's been failing, S3 data is stale.

```bash
# Via Dagster UI or CLI, check the last 5 runs of the sync job
# Job name: snowflake_to_databricks_share_refresh_job
# Cron: 0 */4 * * *  (every 4 hours)
# Owner: Alex Kan
```

**Record:**
- Last successful run timestamp: ___________
- Last 5 run statuses: ___________
- Any failures in the past 7 days: ___________

---

## Phase 1: Claim Validation -- Supply Aggregates (Claims 1, 2, 7)

**Goal:** Validate the headline supply numbers across all three surfaces.
**Priority:** HIGHEST -- these are the numbers Bloomberg cited directly.
**Time estimate:** 30 minutes
**Gate:** S1 and S2 agree within $1M. S3 agrees within $10M or staleness is documented.

### 1.1 USDT Total Net Change (Claim 1)

Run PROOF-1A (S1) and PROOF-1B (S2) from the companion doc. Then run the S3 equivalent:

```sql
-- S3: Tether Iceberg (what they actually see)
-- If Iceberg is queryable from Snowflake:
SELECT
  date_day,
  ROUND(SUM(supply_usd), 0) AS total_usdt_supply
FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1.tether
  .agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18
WHERE asset_symbol = 'USDT'
  AND date_day IN ('2026-01-31', '2026-02-18')
GROUP BY date_day
ORDER BY date_day
LIMIT 2;
```

**Record results in this table:**

| Surface | Jan 31 Supply | Feb 18 Supply | Net Change | % Change |
|---------|--------------|--------------|------------|----------|
| PDF sent to Bloomberg | (from doc) | (from doc) | -$1.49B | -0.80% |
| S1: Snowflake Prod | _________ | _________ | _________ | _________ |
| S2: Tether Snowflake | _________ | _________ | _________ | _________ |
| S3: Tether Iceberg | _________ | _________ | _________ | _________ |

**Discrepancy analysis:**
- S1 vs PDF: _________ (should be exact match)
- S1 vs S2: _________ (should be < $1M)
- S2 vs S3: _________ (delta = sync lag; if > $10M, investigate Dagster job)

### 1.2 Chain-by-Chain Breakdown (Claim 2)

Run PROOF-2A (S1) and PROOF-2B (S2). For S3:

```sql
-- S3: Chain-by-chain from Iceberg
WITH supply AS (
  SELECT
    chain_name,
    MAX(CASE WHEN date_day = '2026-01-31' THEN supply_usd END) AS supply_jan31,
    MAX(CASE WHEN date_day = '2026-02-18' THEN supply_usd END) AS supply_feb18
  FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1.tether
    .agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18
  WHERE asset_symbol = 'USDT'
    AND date_day IN ('2026-01-31', '2026-02-18')
  GROUP BY chain_name
)
SELECT
  chain_name,
  ROUND(supply_jan31, 0) AS supply_jan31,
  ROUND(supply_feb18, 0) AS supply_feb18,
  ROUND(supply_feb18 - supply_jan31, 0) AS supply_change,
  ROUND(100.0 * (supply_feb18 - supply_jan31)
    / NULLIF(supply_jan31, 0), 2) AS pct_change
FROM supply
WHERE supply_jan31 IS NOT NULL AND supply_feb18 IS NOT NULL
ORDER BY supply_change ASC
LIMIT 30;
```

**Record results:**

| Chain | PDF Sent | S1 (Frontend) | S2 (Tether SF) | S3 (Tether Iceberg) | S1 vs PDF Match? |
|-------|----------|--------------|----------------|--------------------|----|
| Ethereum | -$3.0B | _________ | _________ | _________ | |
| Mantle | -$73M | _________ | _________ | _________ | |
| Arbitrum | -$47M | _________ | _________ | _________ | |
| Optimism | -$23M | _________ | _________ | _________ | |
| Kaia | -$15M | _________ | _________ | _________ | |
| Tron | +$834M | _________ | _________ | _________ | |
| Solana | +$302M | _________ | _________ | _________ | |
| Aptos | +$276M | _________ | _________ | _________ | |
| Plasma | +$234M | _________ | _________ | _________ | |
| Polygon | +$44M | _________ | _________ | _________ | |

### 1.3 USDT Peak + Competitor Growth (Claim 7)

Run PROOF-7A through PROOF-7F. For S3:

```sql
-- S3: USDT peak from Iceberg
SELECT
  date_day,
  ROUND(SUM(supply_usd), 0) AS total_usdt_supply
FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1.tether
  .agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18
WHERE asset_symbol = 'USDT'
  AND date_day BETWEEN '2026-01-01' AND '2026-01-15'
GROUP BY date_day
ORDER BY total_usdt_supply DESC
LIMIT 5;
```

```sql
-- S3: Competitor stablecoins from Iceberg
WITH supply AS (
  SELECT
    asset_symbol,
    date_day,
    SUM(supply_usd) AS supply
  FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1.tether
    .agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18
  WHERE asset_symbol IN ('USDT', 'USDC', 'USDS', 'PYUSD', 'RLUSD')
    AND date_day IN ('2026-01-31', '2026-02-18')
  GROUP BY asset_symbol, date_day
)
SELECT
  asset_symbol,
  ROUND(MAX(CASE WHEN date_day = '2026-01-31' THEN supply END), 0) AS jan31,
  ROUND(MAX(CASE WHEN date_day = '2026-02-18' THEN supply END), 0) AS feb18,
  ROUND(100.0 * (MAX(CASE WHEN date_day = '2026-02-18' THEN supply END)
    - MAX(CASE WHEN date_day = '2026-01-31' THEN supply END))
    / NULLIF(MAX(CASE WHEN date_day = '2026-01-31' THEN supply END), 0), 2) AS pct_change
FROM supply
GROUP BY asset_symbol
ORDER BY jan31 DESC
LIMIT 10;
```

**Record results:**

| Stablecoin | PDF % Change | S1 % Change | S2 % Change | S3 % Change |
|------------|-------------|-------------|-------------|-------------|
| USDT | -0.80% | _________ | _________ | _________ |
| USDC | +5.0% | _________ | _________ | _________ |
| USDS | +9.4% | _________ | _________ | _________ |
| PYUSD | +12.6% | _________ | _________ | _________ |
| RLUSD | +12.1% | _________ | _________ | _________ |

---

## Phase 2: Claim Validation -- Internal-Only Tables (Claims 3, 4, 5, 6)

**Goal:** Validate the address-level and transfer-level claims against our internal tables. Document that these are NOT available in the Tether pipeline.
**Priority:** HIGH -- these substantiate the "genuine burns, not accounting artifacts" narrative.
**Time estimate:** 45 minutes
**Gate:** S1 numbers match PDF within rounding. S2/S3 columns documented as N/A.

### 2.1 Total ETH USDT Including Treasury (Claim 3)

Run PROOF-3A. This hits `FACT_ETHEREUM_STABLECOIN_BALANCES` (87B+ rows) -- use an appropriate warehouse.

```sql
-- S1: Total USDT on Ethereum, ALL addresses
-- WARNING: This table has 87B+ rows. The date filter is critical for performance.
SELECT
  date,
  ROUND(SUM(stablecoin_supply), 0) AS total_supply_all_addresses
FROM PC_DBT_DB.PROD.FACT_ETHEREUM_STABLECOIN_BALANCES
WHERE symbol = 'USDT'
  AND date IN ('2026-01-31', '2026-02-18')
GROUP BY date
ORDER BY date
LIMIT 2;
```

**Record:**

| Date | PDF Value | S1 Query Result | Delta |
|------|-----------|----------------|-------|
| 2026-01-31 | $100.37B | _________ | _________ |
| 2026-02-18 | $96.89B | _________ | _________ |
| Net | -$3.48B | _________ | _________ |

**S2/S3 note:** The Tether Databricks share does not include address-level balance data. The closest equivalent is `bridge_supply.native_usd`, but this is broken post-Feb-3 (see Phase 3). Document as: **"Not available in Tether pipeline. Tether receives circulating supply only via symbol_chain table, and component breakdown via bridge_supply table (currently regressed)."**

### 2.2 Address Category Breakdown (Claim 4)

Run PROOF-4A. This joins balances against premint/bridge address lists.

**Record:**

| Category | PDF Value | S1 Query Result | Delta |
|----------|-----------|----------------|-------|
| Circulating | -$3.0B | _________ | _________ |
| Premint/Treasury | -$546M | _________ | _________ |
| Bridge | +$66M | _________ | _________ |

**S2/S3 note:** Same as 2.1. Not available.

### 2.3 Burns vs Mints Totals (Claim 5)

Run PROOF-5A. This hits `FACT_ETHEREUM_STABLECOIN_TRANSFERS` (736M rows).

**Record:**

| Metric | PDF Value | S1 Query Result | Delta |
|--------|-----------|----------------|-------|
| Total Burned | $8.55B | _________ | _________ |
| Total Minted | $5.60B | _________ | _________ |
| Net | -$2.95B | _________ | _________ |

**Reconciliation check:** Compare net burns/mints (-$2.95B) against circulating supply change (-$3.0B from Claim 2). Document the delta and explain:
- Balances = EOD snapshots with forward-fill; transfers = event-time
- Price source may differ (coingecko daily vs event-time)
- Expected tolerance: < 5% of the total movement

**S2/S3 note:** Transfer-level data is not in the Tether pipeline. Document as: **"Not available. Tether does not receive transfer-level data, mint/burn flags, or transaction hashes."**

### 2.4 Daily Burns/Mints + Largest Transactions (Claim 6)

Run PROOF-6A, PROOF-6B, PROOF-6C, PROOF-6D.

**Daily table -- record top 5 discrepancies (if any):**

| Date | PDF Burns | S1 Burns | PDF Mints | S1 Mints | Match? |
|------|-----------|----------|-----------|----------|--------|
| Feb 6 | $2.14B | _________ | $690M | _________ | |
| Feb 10 | $4.37B | _________ | $3.84B | _________ | |
| (fill remaining) | | | | | |

**Tx hash verification -- spot-check the 3 largest:**

| Tx Hash | PDF Amount | S1 Amount | On-Chain (Etherscan)? |
|---------|-----------|----------|----------------------|
| `0x8ed1a148...` (Feb 10 $3.5B burn) | $3.50B | _________ | _________ |
| `0x5164c9fa...` (Feb 6 $1.1B burn) | $1.10B | _________ | _________ |
| `0xd39e67e2...` (Feb 10 $3.5B mint) | $3.50B | _________ | _________ |

**On-chain verification:** For the top 3 transactions, cross-reference against Etherscan to confirm our Flipside-sourced data matches the blockchain. This provides a ground-truth anchor independent of our pipeline.

---

## Phase 3: Tether Pipeline Health Assessment

**Goal:** Document the current state of all three Tether Databricks tables and the bridge supply regression.
**Priority:** HIGH -- this is what Tether actually sees and will use to challenge our numbers.
**Time estimate:** 30 minutes
**Gate:** Bridge supply regression documented with before/after proof. Sync freshness recorded.

### 3.1 Bridge Supply Regression Proof

Run PROOF-REGRESSION from the companion doc. This shows the cliff at Feb 3.

```sql
-- Show the regression cliff: native_usd should drop sharply after Feb 3
SELECT
  date,
  ROUND(native_usd, 0)          AS native_usd,
  ROUND(bridged_usd, 0)         AS bridged_usd,
  ROUND(not_issued_usd, 0)      AS not_issued_usd,
  ROUND(net_circulation_usd, 0) AS net_circ_usd
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
WHERE asset_symbol = 'USDT'
  AND chain_name = 'ethereum'
  AND date BETWEEN '2026-01-28' AND '2026-02-10'
ORDER BY date
LIMIT 14;
```

**Record:**

| Date | native_usd | bridged_usd | not_issued_usd | net_circ_usd | Notes |
|------|-----------|-------------|----------------|-------------|-------|
| Jan 28 | _________ | _________ | _________ | _________ | Pre-regression |
| Jan 29 | _________ | _________ | _________ | _________ | Pre-regression |
| Jan 30 | _________ | _________ | _________ | _________ | Pre-regression |
| Jan 31 | _________ | _________ | _________ | _________ | Pre-regression |
| Feb 1 | _________ | _________ | _________ | _________ | Pre-regression |
| Feb 2 | _________ | _________ | _________ | _________ | Pre-regression |
| **Feb 3** | _________ | _________ | _________ | _________ | **REGRESSION START** |
| Feb 4 | _________ | _________ | _________ | _________ | Post-regression |
| Feb 5 | _________ | _________ | _________ | _________ | Post-regression |

**Expected pattern:**
- Pre-Feb-3: `native_usd` ~ $100B+, `bridged_usd` ~ -$5B, `not_issued_usd` ~ $2-5B
- Post-Feb-3: `native_usd` drops by tens of billions, `bridged_usd` collapses to ~$0, `not_issued_usd` ~ $0
- `net_circ_usd` stays roughly similar (errors cancel)

### 3.2 Iceberg Sync Freshness

```sql
-- S2: Snowflake source freshness
SELECT 'symbol_chain (S2)' AS table_name, MAX(date_day) AS latest, COUNT(*) AS rows
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_SYMBOL_CHAIN_STANDARD_8D737A18
UNION ALL
SELECT 'bridge_supply (S2)', MAX(date), COUNT(*)
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
UNION ALL
SELECT 'binance_bridge (S2)', MAX(date), COUNT(*)
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BINANCE_BRIDGE_STANDARD_8D737A18
LIMIT 5;
```

```sql
-- S3: Iceberg freshness (if queryable)
SELECT 'symbol_chain (S3)' AS table_name, MAX(date_day) AS latest, COUNT(*) AS rows
FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1.tether
  .agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18
UNION ALL
SELECT 'bridge_supply (S3)', MAX(date), COUNT(*)
FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1.tether
  .agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18
LIMIT 5;
```

**Record:**

| Table | S2 Latest Date | S2 Rows | S3 Latest Date | S3 Rows | Lag (days) |
|-------|---------------|---------|---------------|---------|-----------|
| symbol_chain | _________ | _________ | _________ | _________ | _________ |
| bridge_supply | _________ | _________ | _________ | _________ | _________ |
| binance_bridge | _________ | _________ | _________ | _________ | _________ |

### 3.3 S2 vs S3 Row-Level Comparison

Pick a single reference date (Feb 18, 2026) and compare S2 vs S3 row-by-row for USDT:

```sql
-- S2 snapshot
SELECT
  chain_name, asset_symbol, ROUND(supply_usd, 2) AS supply_usd
FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_SYMBOL_CHAIN_STANDARD_8D737A18
WHERE asset_symbol = 'USDT' AND date_day = '2026-02-18'
ORDER BY chain_name
LIMIT 30;
```

```sql
-- S3 snapshot (if queryable)
SELECT
  chain_name, asset_symbol, ROUND(supply_usd, 2) AS supply_usd
FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1.tether
  .agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18
WHERE asset_symbol = 'USDT' AND date_day = '2026-02-18'
ORDER BY chain_name
LIMIT 30;
```

**Diff any mismatches:** If S2 and S3 diverge, it means the Iceberg sync has failed or is stale for those rows. Record which chains/dates are affected.

---

## Phase 4: Cross-Surface Reconciliation

**Goal:** Prove that all three surfaces agree (or document exactly where and why they don't).
**Priority:** MEDIUM -- important for completeness but the headline validation is in Phases 1-2.
**Time estimate:** 20 minutes
**Gate:** Reconciliation table completed. All discrepancies explained.

### 4.1 Frontend vs Tether Snowflake

Run PROOF-CROSS from the companion doc. This does a FULL OUTER JOIN of S1 and S2 for USDT on Feb 18.

**Record:**

| Chain | S1 (Frontend) | S2 (Tether SF) | Difference | Explanation |
|-------|--------------|----------------|------------|-------------|
| ethereum | _________ | _________ | _________ | |
| tron | _________ | _________ | _________ | |
| solana | _________ | _________ | _________ | |
| (etc.) | | | | |

**Expected:** Differences should be $0 or < $1 (float rounding). If any chain shows a material difference, investigate whether it's a contract-level vs symbol-level aggregation issue (see companion doc Section 2.3).

### 4.2 Tether Snowflake vs Tether Iceberg

Use the S2 vs S3 comparison from Phase 3.3. Aggregate to a single reconciliation number:

```sql
-- Net difference across all USDT chains
-- Positive = S2 has more supply than S3 (S3 is stale/missing data)
WITH s2 AS (
  SELECT chain_name, SUM(supply_usd) AS supply
  FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_SYMBOL_CHAIN_STANDARD_8D737A18
  WHERE asset_symbol = 'USDT' AND date_day = '2026-02-18'
  GROUP BY chain_name
),
s3 AS (
  SELECT chain_name, SUM(supply_usd) AS supply
  FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1.tether
    .agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18
  WHERE asset_symbol = 'USDT' AND date_day = '2026-02-18'
  GROUP BY chain_name
)
SELECT
  COALESCE(s2.chain_name, s3.chain_name) AS chain,
  ROUND(s2.supply, 0) AS s2_supply,
  ROUND(s3.supply, 0) AS s3_supply,
  ROUND(COALESCE(s2.supply, 0) - COALESCE(s3.supply, 0), 0) AS diff
FROM s2
FULL OUTER JOIN s3 ON s2.chain_name = s3.chain_name
WHERE COALESCE(s2.supply, 0) - COALESCE(s3.supply, 0) != 0
ORDER BY ABS(COALESCE(s2.supply, 0) - COALESCE(s3.supply, 0)) DESC
LIMIT 30;
```

---

## Phase 5: Final Assembly

**Goal:** Write actual numbers into the companion verification doc and produce a summary table.
**Priority:** HIGH -- this is the deliverable.
**Time estimate:** 30 minutes

### 5.1 Update Companion Doc

For each PROOF-* query in `USDT_bloomberg_data_point_verification.md`:
1. Run the query
2. Paste the result below the SQL block as a markdown table
3. Add a **Verdict** line: `CONFIRMED` / `MINOR DISCREPANCY (explain)` / `DISCREPANCY (explain)`

### 5.2 Master Reconciliation Table

Create this summary table at the top of the companion doc:

| # | Claim | PDF Value | S1 (Frontend) | S2 (Tether SF) | S3 (Tether Iceberg) | Verdict |
|---|-------|-----------|--------------|----------------|--------------------|----|
| 1 | USDT net change | -$1.49B | _________ | _________ | _________ | |
| 2 | ETH change | -$3.0B | _________ | _________ | _________ | |
| 2 | Tron change | +$834M | _________ | _________ | _________ | |
| 3 | ETH total incl treasury (Jan 31) | $100.37B | _________ | N/A | N/A | |
| 3 | ETH total incl treasury (Feb 18) | $96.89B | _________ | N/A | N/A | |
| 5 | Total burned | $8.55B | _________ | N/A | N/A | |
| 5 | Total minted | $5.60B | _________ | N/A | N/A | |
| 7 | USDT peak (Jan 5) | $186.84B | _________ | _________ | _________ | |
| 7 | USDC growth | +5.0% | _________ | _________ | _________ | |

### 5.3 Sign-Off Checklist

Before declaring the enrichment complete:

- [ ] All Phase 1 queries executed and recorded (supply aggregates)
- [ ] All Phase 2 queries executed and recorded (internal tables)
- [ ] Bridge supply regression cliff documented with actual numbers
- [ ] Iceberg sync freshness recorded
- [ ] S1 vs S2 reconciliation shows < $1M difference per chain
- [ ] S2 vs S3 reconciliation documented (differences explained by sync lag or noted as issues)
- [ ] Top 3 tx hashes cross-referenced against Etherscan
- [ ] Master reconciliation table populated
- [ ] Each claim marked CONFIRMED or DISCREPANCY with explanation
- [ ] Document reviewed by second engineer

---

## Appendix: Query Execution Order

For efficiency, batch queries by table to minimize warehouse cold-start overhead:

**Batch 1: Aggregation tables (lightweight, < 300K rows each)**
- PROOF-1A, PROOF-2A (S1: `AGG_DAILY_STABLECOIN_BREAKDOWN_SYMBOL_CHAIN`)
- PROOF-7A, PROOF-7B, PROOF-7C, PROOF-7D (S1: `AGG_DAILY_STABLECOIN_BREAKDOWN_SYMBOL`)
- PROOF-1B, PROOF-2B, PROOF-7E, PROOF-7F (S2: `_STANDARD_8D737A18`)
- PROOF-CROSS (S1 vs S2 join)
- PROOF-REGRESSION, PROOF-SYNC (S2: bridge_supply + freshness)

**Batch 2: Iceberg tables (may have latency)**
- S3 equivalents of PROOF-1B, PROOF-2B, PROOF-7E, PROOF-7F
- S2 vs S3 reconciliation

**Batch 3: Heavy tables (billions of rows, use XL warehouse)**
- PROOF-3A (S1: `FACT_ETHEREUM_STABLECOIN_BALANCES` -- 87B rows)
- PROOF-4A (S1: same table, joined to premint/bridge)
- PROOF-5A, PROOF-6A, PROOF-6B, PROOF-6C, PROOF-6D (S1: `FACT_ETHEREUM_STABLECOIN_TRANSFERS` -- 736M rows)
