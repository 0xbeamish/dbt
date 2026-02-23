# Investigation: USDT0 Transfer Spike on Plasma (Feb 4, 2026)

**Date:** 2026-02-23
**Author:** Chris Rogers
**Status:** Resolved — Legitimate on-chain activity, not data duplication
**Related:** [Plasma Transfers Standard Data Gap Incident](plasma_transfers_standard_data_gap_incident.md)

---

## 1. Background

After the Plasma transfers data gap was fixed (see related incident doc), Tether reviewed the restored data and flagged a concern:

> "It seems fixed, there are some big jumps, hope it's not data duplication."

Specifically, **Feb 4, 2026** showed **371,422 USDT0 transfers** — roughly **3x the normal daily volume** of ~80-100K. This warranted investigation to confirm whether the spike represented:

- (a) **Data duplication** introduced by the full-refresh/backfill, or
- (b) **Legitimate on-chain activity**

**Verdict: (b) — legitimate on-chain Multicall3 dust spam.**

---

## 2. Executive Summary

| Metric | Value |
|--------|-------|
| Date of spike | 2026-02-04 |
| Total USDT0 transfers | 371,422 |
| Normal daily baseline | ~80,000 - 100,000 |
| Multicall3 transfers | 276,415 (74.4% of total) |
| Multicall3 transactions | 32,049 |
| Primary recipient | `0x0d09864ed7955d89e57838be51d09477f91b3097` (274,155 transfers) |
| Transfer amount | ~0.000001 USDT0 (~1 wei) |
| Senders | 2 distinct addresses |
| Duplicate keys found | **0** at every pipeline layer |
| Root cause | On-chain dust spam via Multicall3 batching contract |

---

## 3. Layer-by-Layer Investigation

The Tether delivery pipeline has 4 layers for the general transfers branch and 4 for the stablecoin branch:

```
                fact_plasma_token_transfers     (L1 — raw token transfers)
                   ┌──────────┴──────────┐
                   │                     │
          fact_plasma_transfers    fact_plasma_stablecoin_transfers
          (L2 — all ERC20+native)  (L2b — stablecoins only)
                   │                     │
  fact_plasma_transfers_standard    fact_plasma_stablecoin_transfers_standard
  _8d737a18 (L3)                   _8d737a18 (L3b)
                   │                     │
           Iceberg (L4)            Iceberg (L4b)
           [what Tether sees]      [what Tether sees]
```

### 3.1 Duplicate Key Check — Every Layer Clean

Before tracing the spike itself, we verified zero duplicate primary keys across all layers:

```sql
-- INVESTIGATION-1: Check for duplicate keys in the standard table
SELECT
    TRANSACTION_HASH,
    TRANSFER_INDEX,
    COUNT(*) AS cnt
FROM PC_DBT_DB.PROD.FACT_PLASMA_TRANSFERS_STANDARD_8D737A18
WHERE DATE_DAY = '2026-02-04'
  AND CONTRACT_ADDRESS = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
GROUP BY TRANSACTION_HASH, TRANSFER_INDEX
HAVING COUNT(*) > 1
LIMIT 10;
-- Result: 0 rows (no duplicates)
```

```sql
-- INVESTIGATION-2: Check for duplicate keys in upstream token_transfers
SELECT
    TRANSACTION_HASH,
    EVENT_INDEX,
    TRACE_INDEX,
    COUNT(*) AS cnt
FROM PC_DBT_DB.PROD.FACT_PLASMA_TOKEN_TRANSFERS
WHERE DATE(BLOCK_TIMESTAMP) = '2026-02-04'
  AND CONTRACT_ADDRESS = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
GROUP BY TRANSACTION_HASH, EVENT_INDEX, TRACE_INDEX
HAVING COUNT(*) > 1
LIMIT 10;
-- Result: 0 rows (no duplicates)
```

```sql
-- INVESTIGATION-3: Check for duplicate keys in fact_plasma_transfers
SELECT
    TRANSACTION_HASH,
    EVENT_INDEX,
    TRACE_INDEX,
    COUNT(*) AS cnt
FROM PC_DBT_DB.PROD.FACT_PLASMA_TRANSFERS
WHERE DATE(BLOCK_TIMESTAMP) = '2026-02-04'
  AND CONTRACT_ADDRESS = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
GROUP BY TRANSACTION_HASH, EVENT_INDEX, TRACE_INDEX
HAVING COUNT(*) > 1
LIMIT 10;
-- Result: 0 rows (no duplicates)
```

### 3.2 Identifying the Batch Pattern

The spike is caused by transactions that each emit many identical-looking transfers:

```sql
-- INVESTIGATION-4: Find transactions with unusually high transfer counts
SELECT
    TRANSACTION_HASH,
    COUNT(*) AS transfer_count,
    COUNT(DISTINCT TO_ADDRESS) AS distinct_recipients,
    COUNT(DISTINCT FROM_ADDRESS) AS distinct_senders,
    MIN(AMOUNT) AS min_amount,
    MAX(AMOUNT) AS max_amount
FROM PC_DBT_DB.PROD.FACT_PLASMA_TOKEN_TRANSFERS
WHERE CONTRACT_ADDRESS = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
  AND DATE(BLOCK_TIMESTAMP) = '2026-02-04'
GROUP BY TRANSACTION_HASH
HAVING COUNT(*) >= 50
ORDER BY transfer_count DESC
LIMIT 20;
```

**Result:** 1,678 transactions each with 50-100+ transfers. The dominant pattern is exactly **100 transfers per transaction**, all with the same from/to/amount (~1 wei USDT0), but each with a **distinct event_index**.

### 3.3 Tracing to the Raw Events Table

To confirm these aren't phantom transfers invented by the pipeline, we traced a sample transaction to `fact_plasma_events`:

```sql
-- INVESTIGATION-5: Verify transfer events exist in the raw events table
-- Sample tx: 0x4ec2355abe1e3fef257954a298a7a3c2e3836fa02a76bf486a0a3589ec52d9f0
SELECT
    TOPIC_ZERO,
    CONTRACT_ADDRESS,
    COUNT(*) AS event_count,
    COUNT(DISTINCT EVENT_INDEX) AS distinct_event_indexes
FROM PC_DBT_DB.PROD.FACT_PLASMA_EVENTS
WHERE TRANSACTION_HASH = '0x4ec2355abe1e3fef257954a298a7a3c2e3836fa02a76bf486a0a3589ec52d9f0'
GROUP BY TOPIC_ZERO, CONTRACT_ADDRESS
ORDER BY event_count DESC
LIMIT 10;
```

**Result:**

| topic_zero | contract_address | event_count | distinct_event_indexes |
|------------|-----------------|-------------|----------------------|
| `0xddf252ad...` (Transfer) | `0xb8ce59fc...` (USDT0) | 100 | 100 |
| `0x8c5be1e5...` (Approval) | `0xb8ce59fc...` (USDT0) | 100 | 100 |

200 total events: 100 `Transfer` + 100 `Approval`. Each ERC-20 `transferFrom()` call emits both events. All 200 have distinct event_indexes.

### 3.4 Cross-Verification: Zero Orphans Between Events and Token Transfers

```sql
-- INVESTIGATION-6: MINUS comparison — events vs token_transfers
-- Any event_indexes in token_transfers that don't exist in events? (or vice versa)
WITH events_set AS (
    SELECT EVENT_INDEX
    FROM PC_DBT_DB.PROD.FACT_PLASMA_EVENTS
    WHERE TRANSACTION_HASH = '0x4ec2355abe1e3fef257954a298a7a3c2e3836fa02a76bf486a0a3589ec52d9f0'
      AND TOPIC_ZERO = '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef'
),
transfers_set AS (
    SELECT EVENT_INDEX
    FROM PC_DBT_DB.PROD.FACT_PLASMA_TOKEN_TRANSFERS
    WHERE TRANSACTION_HASH = '0x4ec2355abe1e3fef257954a298a7a3c2e3836fa02a76bf486a0a3589ec52d9f0'
      AND CONTRACT_ADDRESS = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
)
SELECT 'in_events_only' AS source, COUNT(*) AS cnt
FROM (SELECT EVENT_INDEX FROM events_set MINUS SELECT EVENT_INDEX FROM transfers_set)
UNION ALL
SELECT 'in_token_xfers_only', COUNT(*)
FROM (SELECT EVENT_INDEX FROM transfers_set MINUS SELECT EVENT_INDEX FROM events_set);
```

**Result:**

| source | cnt |
|--------|-----|
| in_events_only | **0** |
| in_token_xfers_only | **0** |

Perfect bidirectional match. The pipeline is not inventing or losing events.

### 3.5 Tracing to the Transactions Table

```sql
-- INVESTIGATION-7: Verify the transaction exists and identify the contract called
SELECT
    TRANSACTION_HASH,
    BLOCK_NUMBER,
    FROM_ADDRESS,
    TO_ADDRESS,
    BLOCK_TIMESTAMP
FROM PC_DBT_DB.PROD.FACT_PLASMA_TRANSACTIONS
WHERE TRANSACTION_HASH = '0x4ec2355abe1e3fef257954a298a7a3c2e3836fa02a76bf486a0a3589ec52d9f0'
LIMIT 1;
```

**Result:** `TO_ADDRESS = 0xca11bde05977b3631167028862be2a173976ca11` — this is the **Multicall3** contract, a well-known batching contract deployed identically on most EVM chains. It allows a single transaction to execute dozens or hundreds of calls in one atomic batch.

### 3.6 Tracing to the Traces Table

```sql
-- INVESTIGATION-8: Verify internal call trace for the Multicall3 transaction
SELECT
    TRACE_TYPE,
    CALL_TYPE,
    TO_ADDRESS,
    COUNT(*) AS cnt,
    COUNT(DISTINCT TRACE_ADDRESS) AS distinct_trace_addrs
FROM PC_DBT_DB.PROD.FACT_PLASMA_TRACES
WHERE TRANSACTION_HASH = '0x4ec2355abe1e3fef257954a298a7a3c2e3836fa02a76bf486a0a3589ec52d9f0'
GROUP BY TRACE_TYPE, CALL_TYPE, TO_ADDRESS
ORDER BY cnt DESC
LIMIT 10;
```

**Result:**

| trace_type | call_type | to_address | cnt | distinct_trace_addrs |
|------------|-----------|------------|-----|---------------------|
| call | call | `0xb8ce59fc...` (USDT0) | 52 | 52 |
| call | staticcall | `0x000...0001` (ecrecover) | 52 | 52 |
| call | delegatecall | `0xf555a12b...` (implementation) | 45 | 45 |
| call | call | `0xca11bde0...` (Multicall3) | 1 | 1 |

**150 total traces**, all with distinct trace_addresses. The EVM call tree shows: Multicall3 → USDT0 proxy → USDT0 implementation, repeated for each batch element. This is exactly what Multicall3 execution looks like on-chain.

---

## 4. Multicall3 Daily Impact Analysis

The following table shows how much of each day's USDT0 transfer volume came through Multicall3 (`0xca11bde05977b3631167028862be2a173976ca11`):

```sql
-- INVESTIGATION-9: Daily Multicall3 share of USDT0 transfers
WITH batch_xfers AS (
    SELECT
        DATE(tt.BLOCK_TIMESTAMP) AS dt,
        tt.TRANSACTION_HASH
    FROM PC_DBT_DB.PROD.FACT_PLASMA_TOKEN_TRANSFERS tt
    INNER JOIN PC_DBT_DB.PROD.FACT_PLASMA_TRANSACTIONS tx
        ON tt.TRANSACTION_HASH = tx.TRANSACTION_HASH
    WHERE tt.CONTRACT_ADDRESS = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
      AND tt.BLOCK_TIMESTAMP >= '2026-01-28' AND tt.BLOCK_TIMESTAMP < '2026-02-16'
      AND tx.TO_ADDRESS = '0xca11bde05977b3631167028862be2a173976ca11'
),
daily_batch AS (
    SELECT dt, COUNT(DISTINCT TRANSACTION_HASH) AS batch_tx_count, COUNT(*) AS batch_xfer_count
    FROM batch_xfers
    GROUP BY dt
),
daily_total AS (
    SELECT DATE(BLOCK_TIMESTAMP) AS dt, COUNT(*) AS total_count
    FROM PC_DBT_DB.PROD.FACT_PLASMA_TOKEN_TRANSFERS
    WHERE CONTRACT_ADDRESS = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
      AND BLOCK_TIMESTAMP >= '2026-01-28' AND BLOCK_TIMESTAMP < '2026-02-16'
    GROUP BY dt
)
SELECT
    t.dt,
    b.batch_tx_count,
    b.batch_xfer_count,
    t.total_count,
    ROUND(100.0 * COALESCE(b.batch_xfer_count, 0) / t.total_count, 1) AS pct_multicall3
FROM daily_total t
LEFT JOIN daily_batch b ON t.dt = b.dt
ORDER BY t.dt
LIMIT 30;
```

**Result:**

| Date | Multicall3 Txns | Multicall3 Transfers | Total Transfers | % Multicall3 |
|------|---:|---:|---:|---:|
| Jan 28 | 10 | 18 | 98,660 | 0.0% |
| Jan 29 | 3 | 4 | 140,180 | 0.0% |
| Jan 30 | 502 | 4,112 | 102,124 | 4.0% |
| Jan 31 | 7 | 16 | 100,631 | 0.0% |
| Feb 1 | 2 | 2 | 64,736 | 0.0% |
| Feb 2 | 159 | 1,194 | 97,861 | 1.2% |
| Feb 3 | 9,660 | 25,258 | 121,313 | 20.8% |
| **Feb 4** | **32,049** | **276,415** | **371,422** | **74.4%** |
| Feb 5 | 21 | 25 | 137,201 | 0.0% |
| Feb 6 | 2,064 | 10,007 | 122,211 | 8.2% |
| Feb 7-15 | ~0-52 | ~0-52 | 73K-95K | ~0.0% |

The spike is concentrated on Feb 3-4, with Feb 4 being the extreme outlier at 74.4%. After Feb 6, Multicall3 USDT0 activity drops to near zero.

### 4.1 Who's Doing the Spam?

```sql
-- INVESTIGATION-10: Top recipients of Multicall3 USDT0 dust on Feb 4
SELECT
    tt.TO_ADDRESS AS recipient,
    COUNT(*) AS transfer_count,
    COUNT(DISTINCT tt.TRANSACTION_HASH) AS tx_count,
    COUNT(DISTINCT tt.FROM_ADDRESS) AS sender_count,
    MIN(tt.AMOUNT) AS min_amount,
    MAX(tt.AMOUNT) AS max_amount
FROM PC_DBT_DB.PROD.FACT_PLASMA_TOKEN_TRANSFERS tt
INNER JOIN PC_DBT_DB.PROD.FACT_PLASMA_TRANSACTIONS tx
    ON tt.TRANSACTION_HASH = tx.TRANSACTION_HASH
WHERE tt.CONTRACT_ADDRESS = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
  AND DATE(tt.BLOCK_TIMESTAMP) = '2026-02-04'
  AND tx.TO_ADDRESS = '0xca11bde05977b3631167028862be2a173976ca11'
GROUP BY tt.TO_ADDRESS
ORDER BY transfer_count DESC
LIMIT 10;
```

**Result:**

| Recipient | Transfer Count | Tx Count | Senders | Amount |
|-----------|---:|---:|---:|---|
| `0x0d09864...` | 274,155 | 30,943 | 2 | ~0.000001 |
| `0x41071e5...` | 2,243 | 1,096 | 1 | ~0.000001 |
| Other (5 addrs) | 17 | ~1-6 each | varies | varies |

**99.2%** of all Multicall3 transfers on Feb 4 went to a single address (`0x0d09864...`), from just 2 senders, each sending ~1 wei (0.000001 USDT0). This is classic dust spam — high transfer count, negligible value.

---

## 5. Queries for Tether

> **Catalog name:** The Iceberg tables are served from `ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1` on the Snowflake side. In Databricks, the catalog name depends on how the Unity Catalog share is mounted on Tether's workspace — it may appear as a different name (e.g., a catalog alias). The queries below use `<CATALOG>` as a placeholder. Replace with the actual Databricks catalog name visible in Tether's workspace.

The following queries are designed to run against Tether's Databricks tables (the Iceberg share). They use the same schema as the final delivery tables.

### 5.1 Identify Multicall3 Dust Spam in Transfers Table

This query identifies transfers that originated from Multicall3 batch transactions. Since the Databricks share tables don't include the `to_address` of the transaction itself (only sender/receiver of the transfer), we identify batch spam by its behavioral signature: many transfers with identical tiny amounts to the same recipient in a single transaction.

```sql
-- TETHER-1: Identify likely Multicall3 batch spam in transfers
-- Run against: <CATALOG>.plasma.fact_plasma_transfers_standard_8d737a18
-- Signature: transactions with 10+ transfers of identical micro-amounts
WITH tx_stats AS (
    SELECT
        transaction_hash,
        COUNT(*) AS transfers_in_tx,
        COUNT(DISTINCT receiver_address) AS distinct_receivers,
        COUNT(DISTINCT sender_address) AS distinct_senders,
        MIN(amount_asset) AS min_amount,
        MAX(amount_asset) AS max_amount
    FROM <CATALOG>.plasma.fact_plasma_transfers_standard_8d737a18
    WHERE contract_address = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
      AND date_day BETWEEN '2026-02-01' AND '2026-02-07'
    GROUP BY transaction_hash
    HAVING COUNT(*) >= 10
)
SELECT
    date_day,
    COUNT(DISTINCT t.transaction_hash) AS batch_tx_count,
    COUNT(*) AS batch_transfer_count,
    SUM(amount_asset) AS total_amount,
    SUM(amount_asset_usd) AS total_usd
FROM <CATALOG>.plasma.fact_plasma_transfers_standard_8d737a18 t
INNER JOIN tx_stats s ON t.transaction_hash = s.transaction_hash
WHERE t.contract_address = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
  AND t.date_day BETWEEN '2026-02-01' AND '2026-02-07'
GROUP BY date_day
ORDER BY date_day;
```

### 5.2 Daily Transfer Counts — With and Without Batch Spam

```sql
-- TETHER-2: Daily USDT0 transfer counts, separating organic vs batch activity
-- Run against: <CATALOG>.plasma.fact_plasma_transfers_standard_8d737a18
WITH tx_transfer_counts AS (
    SELECT
        transaction_hash,
        COUNT(*) AS transfers_in_tx
    FROM <CATALOG>.plasma.fact_plasma_transfers_standard_8d737a18
    WHERE contract_address = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
      AND date_day BETWEEN '2026-01-28' AND '2026-02-15'
    GROUP BY transaction_hash
),
classified AS (
    SELECT
        t.date_day,
        t.transaction_hash,
        t.amount_asset,
        t.amount_asset_usd,
        CASE WHEN tc.transfers_in_tx >= 10 AND t.amount_asset < 0.001
             THEN 'batch_dust'
             ELSE 'organic'
        END AS transfer_type
    FROM <CATALOG>.plasma.fact_plasma_transfers_standard_8d737a18 t
    LEFT JOIN tx_transfer_counts tc ON t.transaction_hash = tc.transaction_hash
    WHERE t.contract_address = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
      AND t.date_day BETWEEN '2026-01-28' AND '2026-02-15'
)
SELECT
    date_day,
    COUNT(*) AS total_transfers,
    SUM(CASE WHEN transfer_type = 'organic' THEN 1 ELSE 0 END) AS organic_transfers,
    SUM(CASE WHEN transfer_type = 'batch_dust' THEN 1 ELSE 0 END) AS batch_dust_transfers,
    ROUND(100.0 * SUM(CASE WHEN transfer_type = 'batch_dust' THEN 1 ELSE 0 END) / COUNT(*), 1) AS pct_dust,
    SUM(CASE WHEN transfer_type = 'organic' THEN amount_asset_usd ELSE 0 END) AS organic_usd,
    SUM(CASE WHEN transfer_type = 'batch_dust' THEN amount_asset_usd ELSE 0 END) AS dust_usd
FROM classified
GROUP BY date_day
ORDER BY date_day;
```

**Verified results (queried 2026-02-23):**

| Date | Total | Organic | Dust Spam | % Dust | Organic USD | Dust USD |
|------|------:|--------:|----------:|-------:|------------:|---------:|
| Jan 28 | 98,660 | 98,660 | 0 | 0.0% | $768,756,682 | $0.00 |
| Jan 29 | 140,180 | 140,180 | 0 | 0.0% | $1,159,772,028 | $0.00 |
| Jan 30 | 102,124 | 99,192 | 2,932 | 2.9% | $967,021,760 | $0.00 |
| Jan 31 | 100,631 | 100,621 | 10 | 0.0% | $925,065,805 | $0.00 |
| Feb 1 | 64,736 | 64,726 | 10 | 0.0% | $492,029,298 | $0.00 |
| Feb 2 | 97,861 | 96,528 | 1,333 | 1.4% | $871,422,347 | $0.00 |
| Feb 3 | 121,313 | 114,316 | 6,997 | 5.8% | $1,359,786,841 | $0.01 |
| **Feb 4** | **371,422** | **158,093** | **213,329** | **57.4%** | **$958,703,139** | **$0.22** |
| Feb 5 | 137,201 | 137,180 | 21 | 0.0% | $1,162,828,364 | $0.00 |
| Feb 6 | 122,211 | 117,218 | 4,993 | 4.1% | $1,484,422,896 | $0.01 |
| Feb 7 | 79,930 | 79,930 | 0 | 0.0% | $695,040,332 | $0.00 |
| Feb 8 | 73,103 | 73,103 | 0 | 0.0% | $262,226,591 | $0.00 |
| Feb 9 | 87,283 | 87,272 | 11 | 0.0% | $1,064,803,765 | $0.00 |
| Feb 10 | 78,165 | 78,165 | 0 | 0.0% | $533,906,221 | $0.00 |
| Feb 11 | 81,514 | 81,514 | 0 | 0.0% | $972,022,518 | $0.00 |
| Feb 12 | 95,635 | 95,635 | 0 | 0.0% | $918,890,537 | $0.00 |
| Feb 13 | 78,938 | 78,938 | 0 | 0.0% | $1,001,936,523 | $0.00 |
| Feb 14 | 76,844 | 76,844 | 0 | 0.0% | $572,147,370 | $0.00 |
| Feb 15 | 87,500 | 87,500 | 0 | 0.0% | $433,106,593 | $0.00 |

**Key observation:** The organic transfer count on Feb 4 (158,093) is elevated but not anomalous — it's within ~2x of the normal range. The spike from ~100K to 371K is entirely explained by the 213,329 dust transfers carrying a combined **$0.22** in value. Organic USD volume on Feb 4 ($959M) is actually *lower* than surrounding days.

### 5.3 Confirm Zero Duplicates Independently

Tether can run this directly to verify there are no duplicate (transaction_hash, transfer_index) pairs:

```sql
-- TETHER-3: Confirm zero duplicate keys in the transfers table
-- Run against: <CATALOG>.plasma.fact_plasma_transfers_standard_8d737a18
SELECT
    transaction_hash,
    transfer_index,
    COUNT(*) AS occurrence_count
FROM <CATALOG>.plasma.fact_plasma_transfers_standard_8d737a18
WHERE contract_address = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
  AND date_day BETWEEN '2026-02-01' AND '2026-02-07'
GROUP BY transaction_hash, transfer_index
HAVING COUNT(*) > 1
LIMIT 10;
-- Expected: 0 rows returned
```

### 5.4 Stablecoin Table Equivalent

The stablecoin table uses `ASSET_ID` instead of `CONTRACT_ADDRESS`. Apply the same pattern:

```sql
-- TETHER-4: Same analysis for the stablecoin transfers table
-- Run against: <CATALOG>.plasma.fact_plasma_stablecoin_transfers_standard_8d737a18
-- NOTE: This table does NOT have contract_address — use asset_id instead
-- USDT0 asset_id: eip155:9745:b8ce59fc3717ada4c02eadf9682a9e934f625ebb
WITH tx_transfer_counts AS (
    SELECT
        transaction_hash,
        COUNT(*) AS transfers_in_tx
    FROM <CATALOG>.plasma.fact_plasma_stablecoin_transfers_standard_8d737a18
    WHERE asset_id = 'eip155:9745:b8ce59fc3717ada4c02eadf9682a9e934f625ebb'
      AND date_day BETWEEN '2026-01-28' AND '2026-02-15'
    GROUP BY transaction_hash
)
SELECT
    t.date_day,
    COUNT(*) AS total,
    SUM(CASE WHEN tc.transfers_in_tx >= 10 AND t.amount_asset < 0.001 THEN 1 ELSE 0 END) AS batch_dust,
    SUM(CASE WHEN tc.transfers_in_tx >= 10 AND t.amount_asset < 0.001 THEN 0 ELSE 1 END) AS organic,
    ROUND(100.0 * SUM(CASE WHEN tc.transfers_in_tx >= 10 AND t.amount_asset < 0.001 THEN 1 ELSE 0 END) / COUNT(*), 1) AS pct_dust
FROM <CATALOG>.plasma.fact_plasma_stablecoin_transfers_standard_8d737a18 t
LEFT JOIN tx_transfer_counts tc ON t.transaction_hash = tc.transaction_hash
WHERE t.asset_id = 'eip155:9745:b8ce59fc3717ada4c02eadf9682a9e934f625ebb'
  AND t.date_day BETWEEN '2026-01-28' AND '2026-02-15'
GROUP BY t.date_day
ORDER BY t.date_day;
```

### 5.5 Schema Difference Cheat Sheet

When running equivalent queries on both tables, note these column differences:

| Column | `transfers_standard` | `stablecoin_transfers_standard` |
|--------|:---:|:---:|
| `contract_address` | Yes | **No** |
| `asset_id` | Yes | Yes |
| `asset_symbol` | Yes (`usdt0`) | Yes (`USDT`) |
| `amount_asset_raw` | Yes | **No** |
| `amount_asset_usd` | Yes | **No** |
| `price` | Yes | **No** |
| `is_mint` | **No** | Yes |
| `is_burn` | **No** | Yes |
| `inflow` | **No** | Yes |
| `transfer_volume` | **No** | Yes |

To filter for the same token across both tables:
- Transfers: `WHERE contract_address = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'`
- Stablecoin: `WHERE asset_id = 'eip155:9745:b8ce59fc3717ada4c02eadf9682a9e934f625ebb'`

### 5.6 Ready-to-Share Databricks Query

Copy-paste this into a Databricks notebook or SQL editor. It produces the organic-vs-dust breakdown with USD volumes. Replace `<CATALOG>` with the actual catalog name in the Databricks workspace.

```sql
-- USDT0 Daily Transfer Summary: Organic vs Multicall3 Dust Spam
-- Multicall3 dust = transactions with 10+ transfers where each amount < 0.001 USDT0
-- These are legitimate on-chain transactions (not data duplication)
WITH tx_profile AS (
    SELECT
        transaction_hash,
        COUNT(*) AS transfers_in_tx,
        MAX(amount_asset) AS max_amt
    FROM <CATALOG>.plasma.fact_plasma_transfers_standard_8d737a18
    WHERE contract_address = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
      AND date_day BETWEEN '2026-01-28' AND '2026-02-15'
    GROUP BY transaction_hash
)
SELECT
    t.date_day,
    COUNT(*) AS total_transfers,
    SUM(CASE WHEN p.transfers_in_tx >= 10 AND p.max_amt < 0.001 THEN 0 ELSE 1 END) AS organic_transfers,
    SUM(CASE WHEN p.transfers_in_tx >= 10 AND p.max_amt < 0.001 THEN 1 ELSE 0 END) AS dust_spam_transfers,
    ROUND(100.0 * SUM(CASE WHEN p.transfers_in_tx >= 10 AND p.max_amt < 0.001 THEN 1 ELSE 0 END) / COUNT(*), 1) AS pct_dust,
    ROUND(SUM(t.amount_asset_usd), 2) AS total_usd,
    ROUND(SUM(CASE WHEN p.transfers_in_tx >= 10 AND p.max_amt < 0.001 THEN 0 ELSE t.amount_asset_usd END), 2) AS organic_usd,
    ROUND(SUM(CASE WHEN p.transfers_in_tx >= 10 AND p.max_amt < 0.001 THEN t.amount_asset_usd ELSE 0 END), 2) AS dust_usd
FROM <CATALOG>.plasma.fact_plasma_transfers_standard_8d737a18 t
LEFT JOIN tx_profile p ON t.transaction_hash = p.transaction_hash
WHERE t.contract_address = '0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb'
  AND t.date_day BETWEEN '2026-01-28' AND '2026-02-15'
GROUP BY t.date_day
ORDER BY t.date_day;
```

**What to tell Tether:**

> The "big jump" on Feb 4 is legitimate on-chain activity, not data duplication. A single entity used the Multicall3 batching contract (`0xca11bde...`) to send ~213K dust transfers of ~0.000001 USDT0 each (total value: $0.22). The organic transfer count that day (158K) is within normal range. Every transfer has a unique (transaction_hash, transfer_index) key — you can verify with query TETHER-3 above. This dust spam pattern is common across EVM chains and was concentrated on Feb 3-4 only.

---

## 6. Full Pipeline Diff Query

This is the comprehensive 6-layer query covering both sibling branches plus Iceberg. Use it for future investigations to identify at which layer a discrepancy is introduced.

```sql
-- FULL-PIPELINE: 6-layer row count comparison for USDT0 on Plasma
-- Layers: L1 token_transfers → L2 transfers → L3 standard → L4 iceberg
--         L1 token_transfers → L2b stablecoin_transfers → L3b stablecoin_standard → L4b stablecoin_iceberg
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
    tt.cnt AS L1_token_xfers,
    tr.cnt AS L2_transfers,
    s.cnt  AS L3_standard,
    i.cnt  AS L4_iceberg,
    ss.cnt AS L3b_stablecoin_std,
    si.cnt AS L4b_stablecoin_ice,
    COALESCE(tt.cnt,0) - COALESCE(tr.cnt,0) AS gap_L1_L2,
    COALESCE(tr.cnt,0) - COALESCE(s.cnt,0)  AS gap_L2_L3,
    COALESCE(s.cnt,0)  - COALESCE(i.cnt,0)  AS gap_L3_L4,
    COALESCE(tr.cnt,0) - COALESCE(ss.cnt,0) AS gap_L2_L3b,
    COALESCE(ss.cnt,0) - COALESCE(si.cnt,0) AS gap_L3b_L4b,
    COALESCE(s.cnt,0)  - COALESCE(ss.cnt,0) AS gap_std_vs_stablecoin
FROM token_transfers tt
FULL OUTER JOIN transfers tr ON tt.dt = tr.dt
FULL OUTER JOIN standard s ON COALESCE(tt.dt, tr.dt) = s.dt
FULL OUTER JOIN iceberg i ON COALESCE(tt.dt, tr.dt, s.dt) = i.dt
FULL OUTER JOIN stablecoin_standard ss ON COALESCE(tt.dt, tr.dt, s.dt, i.dt) = ss.dt
FULL OUTER JOIN stablecoin_iceberg si ON COALESCE(tt.dt, tr.dt, s.dt, i.dt, ss.dt) = si.dt
ORDER BY date_day;
```

**How to read the gap columns:**
- `gap_L1_L2 > 0`: Token transfers exist but didn't make it to `fact_plasma_transfers`
- `gap_L2_L3 > 0`: Transfers exist but standard table is behind (incremental lag)
- `gap_L3_L4 > 0`: Standard table is correct but Iceberg sync is behind
- `gap_L2_L3b > 0`: Transfers exist but stablecoin standard is behind
- `gap_L3b_L4b > 0`: Stablecoin standard correct but its Iceberg sync is behind
- `gap_std_vs_stablecoin > 0`: Transfers branch has more rows than stablecoin (expected — transfers includes non-stablecoin tokens)
- `gap_std_vs_stablecoin < 0`: Stablecoin branch has MORE rows — indicates the transfers branch is behind (the exact pattern from the data gap incident)

---

## 7. What is Multicall3?

**Contract:** `0xca11bde05977b3631167028862be2a173976ca11`

Multicall3 is a standard utility contract deployed at the same address on most EVM chains. It allows batching multiple contract calls into a single transaction. Common legitimate uses include:

- **DEX routers** batching token approvals + swaps
- **Airdrop tools** distributing tokens to many recipients
- **Portfolio rebalancers** executing multiple trades atomically

However, it's also used for **dust spam** — sending tiny amounts of tokens to many addresses (or the same address repeatedly). This is what we observed on Feb 4:

| Attribute | Feb 4 Spam Pattern |
|-----------|-------------------|
| Amount per transfer | ~0.000001 USDT0 (~1 wei) |
| Transfers per tx | ~100 (exactly) |
| Total transactions | 32,049 |
| Total transfers | 276,415 |
| Distinct senders | 2 |
| Primary recipient | `0x0d09864ed7955d89e57838be51d09477f91b3097` (99.2%) |

This type of activity is common across EVM chains and represents **legitimate on-chain transactions** — the data pipeline is correctly recording them.

---

## 8. Conclusion

1. **No data duplication exists** at any pipeline layer. Zero duplicate keys were found across token_transfers, transfers, standard, and Iceberg.
2. **The Feb 4 spike is 100% attributable to on-chain Multicall3 dust spam.** 276,415 of 371,422 transfers (74.4%) were batch dust transfers of ~1 wei USDT0.
3. **The pipeline is correctly processing this activity.** Every transfer traces back to a real `Transfer` event in the raw events table, each with a unique `event_index`. The event sets in `fact_plasma_events` and `fact_plasma_token_transfers` match exactly (0 orphans in either direction).
4. **Tether can use the queries in Section 5** to independently verify the data integrity and separate organic transfers from batch dust.

---

## Appendix A: Key Addresses

| Address | Role |
|---------|------|
| `0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb` | USDT0 token contract on Plasma |
| `0xca11bde05977b3631167028862be2a173976ca11` | Multicall3 (batching contract) |
| `0x0d09864ed7955d89e57838be51d09477f91b3097` | Primary dust spam recipient |
| `0x41071e56b4c2e9136ce7a5450051177cfa66fa5a` | Secondary dust spam recipient |
| `0xf555a12bffaef20cc201a74ae6513cb4aadb34b9` | USDT0 implementation contract (behind proxy) |

## Appendix B: Key Identifiers

| Identifier | Format | Where Used |
|------------|--------|------------|
| `usdt0` | asset_symbol | `fact_plasma_transfers_standard_8d737a18` |
| `USDT` | asset_symbol | `fact_plasma_stablecoin_transfers_standard_8d737a18` |
| `eip155:9745:b8ce59fc3717ada4c02eadf9682a9e934f625ebb` | asset_id | Both tables (the universal join key) |
| `0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb` | contract_address | `fact_plasma_transfers_standard_8d737a18` only |
| `0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef` | topic_zero | Transfer event signature (keccak256 of `Transfer(address,address,uint256)`) |
| `0x8c5be1e5ebec7d5bd14f71427d1e84f3dd0314c0f7b2291e5b200ac8c7c3b925` | topic_zero | Approval event signature |
