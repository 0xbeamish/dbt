# NextGen EVM Unified Table Enablement Rollout

## Summary

This document tracks the progressive enablement of all EVM chains into the NextGen unified tables (`FACT_EVENTS`, `FACT_TRANSACTIONS`, `FACT_BLOCKS`, `FACT_TRACES`). The unified tables aggregate Gold-layer data from each chain into a single queryable interface per fact type.

**Approach:** Chains are rolled out in tiers based on `FACT_EVENTS` row count to manage compute costs and catch issues early. Small chains are enabled first (Day 1), followed by Medium chains, and finally Large chains. Each batch is verified before proceeding to the next.

**Current state (as of 2026-03-09):**
- Ethereum and Linea are fully enabled across all four fact types.
- Day 1 batch (5 Small + 2 Medium chains) has been submitted for build.
- Gnosis is blocked pending Gold model completion.

---

## Enablement Tracking Table

**Column meaning:** Each fact type column shows the chain's **unified table enablement status** (whether data flows into `GOLD.EVM.FACT_*`). This is distinct from Gold model availability, which is tracked in `evm_chains_config.sql` via the `available_facts` field.

**Status legend:**
- :white_check_mark: = Enabled and running in unified tables
- :hourglass: = Enabled in config, pending initial build
- -- = Not yet enabled in unified tables
- N/A = No Gold model exists for this chain/fact type
- :x: = Blocked

### Large Tier (5B+ events rows)

| Chain | Tier | Events Rows | Events | Transactions | Blocks | Traces | Notes |
|-------|------|-------------|--------|--------------|--------|--------|-------|
| BSC | Large | 44,830,089,985 | -- | -- | -- | -- | Largest chain by events volume |
| Polygon | Large | 39,944,185,672 | -- | -- | -- | -- | |
| Base | Large | 21,905,184,767 | -- | -- | -- | -- | |
| Worldchain | Large | 7,038,319,207 | -- | -- | -- | -- | |
| Arbitrum | Large | 6,936,274,663 | -- | -- | -- | -- | |
| Optimism | Large | 6,806,047,633 | -- | -- | -- | -- | |
| Celo | Large | 5,707,784,959 | -- | -- | -- | -- | |

### Medium Tier (500M-5B events rows)

| Chain | Tier | Events Rows | Events | Transactions | Blocks | Traces | Notes |
|-------|------|-------------|--------|--------------|--------|--------|-------|
| Tron | Medium | 4,818,454,637 | -- | -- | -- | N/A | No traces Gold table |
| Kaia | Medium | 3,988,146,927 | -- | -- | -- | -- | |
| ZkSync | Medium | 3,066,849,650 | -- | -- | -- | -- | |
| Avalanche | Medium | 2,846,817,792 | -- | -- | -- | -- | |
| Berachain | Medium | 2,470,469,594 | -- | -- | -- | N/A | Traces deferred |
| Sei | Medium | 1,614,052,934 | -- | -- | -- | -- | |
| Sonic | Medium | 1,219,227,845 | -- | -- | -- | -- | |
| Soneium | Medium | 1,150,945,991 | :hourglass: | -- | -- | N/A | Day 1 batch (events only); traces deferred |
| Abstract | Medium | 1,117,484,156 | :hourglass: | -- | -- | N/A | Day 1 batch (events only); traces deferred |
| Plasma | Medium | 864,924,217 | -- | -- | -- | -- | |
| Monad | Medium | 671,942,363 | -- | -- | -- | -- | |

### Small Tier (<500M events rows)

| Chain | Tier | Events Rows | Events | Transactions | Blocks | Traces | Notes |
|-------|------|-------------|--------|--------------|--------|--------|-------|
| HyperEVM | Small | 465,891,940 | -- | -- | -- | -- | |
| Unichain | Small | 413,406,275 | :hourglass: | -- | -- | -- | Day 1 batch (events only) |
| Ink | Small | 241,062,291 | :hourglass: | -- | -- | -- | Day 1 batch (events only) |
| Plume | Small | 207,652,812 | :hourglass: | -- | -- | N/A | Day 1 batch (events only); traces deferred |
| Story | Small | 132,951,494 | :hourglass: | -- | -- | N/A | Day 1 batch (events only); traces deferred |
| Tempo | Small | 167,061 | -- | -- | -- | N/A | Traces deferred |
| Codex | Small | 50,429 | :hourglass: | -- | -- | -- | Day 1 batch (events only) |

### Already Enabled

| Chain | Tier | Events Rows | Events | Transactions | Blocks | Traces | Notes |
|-------|------|-------------|--------|--------------|--------|--------|-------|
| Ethereum | Large | 6,391,893,944 | :white_check_mark: | :white_check_mark: | :white_check_mark: | :white_check_mark: | Reference implementation |
| Linea | Medium | 787,069,724 | :white_check_mark: | :white_check_mark: | :white_check_mark: | :white_check_mark: | |

### Blocked

| Chain | Tier | Events Rows | Events | Transactions | Blocks | Traces | Notes |
|-------|------|-------------|--------|--------------|--------|--------|-------|
| Gnosis | - | 0 | :x: | :x: | :x: | :x: | BLOCKED - needs Gold build first |

---

## Rollout Schedule

### Day 1 - Sunday, Mar 9
**Batch:** Small + low-Medium chains (Day 1 batch)
- Codex, Ink, Plume, Story, Unichain (Small); Abstract, Soneium (Medium)
- **Total events rows added:** ~3,263,551,608
- **Action:** Enable in `evm_chains_config.sql`, submit PR, trigger build
- **Verify:** Row counts match Gold tables, no duplicates

### Day 2 - Monday, Mar 10
**Batch:** Remaining Small chains (validated)
- HyperEVM, Tempo, Monad
- **Total events rows added:** ~1,137,981,364
- **Verify:** Day 1 chains healthy, proceed with Day 2

### Day 3 - Tuesday, Mar 11
**Batch:** Medium chains — lower half (validated)
- Sonic, Sei, Avalanche
- **Total events rows added:** ~5,680,098,571
- **Verify:** Day 2 chains healthy, incremental catches up

### Day 4 - Wednesday, Mar 12
**Batch:** Medium chains — upper half (validated)
- ZkSync, Kaia
- **Total events rows added:** ~7,054,996,577
- **Verify:** Day 3 chains healthy, warehouse sizing adequate

### Day 5 - Thursday, Mar 13
**Batch:** Large chains — lower half (validated)
- Celo, Arbitrum
- **Total events rows added:** ~12,644,059,622
- **Verify:** Day 4 chains healthy, monitor warehouse queue times

### Day 6 - Friday, Mar 14
**Batch:** Large chains — upper half (validated)
- Base
- **Total events rows added:** ~21,905,184,767
- **Verify:** Day 5 chains healthy, unified tables stable

### Day 7+ - Saturday, Mar 15+
**Batch:** Largest chains (validated)
- Polygon, BSC
- **Total events rows added:** ~84,774,275,657
- **Verify:** Full rollout complete for validated chains
- **Note:** May need warehouse upsizing for initial full-refresh catch-up

### Pending Validation (slotted when validated)
**These chains are awaiting validation on the tracker. Enable as they reach Validated=GREEN.**
- Berachain (Medium, 2.5B events) — slot into Day 3 or Day 4
- Optimism (Large, 6.8B events) — slot into Day 5
- Plasma (Medium, 865M events) — slot into Day 2 or Day 3
- Tron (Medium, 4.8B events) — slot into Day 4
- Worldchain (Large, 7.0B events) — slot into Day 6

---

## Verification Queries

Run these after each batch to confirm successful enablement.

### 1. Row count comparison per chain (events)

```sql
-- Compare unified table row counts against individual Gold tables
-- Run after each batch to verify completeness
SELECT
    chain,
    COUNT(*) AS unified_row_count
FROM GOLD.EVM.FACT_EVENTS
GROUP BY chain
ORDER BY unified_row_count DESC
LIMIT 50;
```

### 2. Check for duplicates

```sql
-- Check for duplicate rows in unified events table for a specific chain
SELECT
    chain,
    block_number,
    event_index,
    tx_hash,
    COUNT(*) AS cnt
FROM GOLD.EVM.FACT_EVENTS
WHERE chain = '<CHAIN_NAME>'
GROUP BY chain, block_number, event_index, tx_hash
HAVING cnt > 1
LIMIT 100;
```

### 3. Freshness check

```sql
-- Verify each chain's most recent block_timestamp in unified table
SELECT
    chain,
    MAX(block_timestamp) AS latest_timestamp,
    DATEDIFF('hour', MAX(block_timestamp), CURRENT_TIMESTAMP()) AS hours_behind
FROM GOLD.EVM.FACT_EVENTS
GROUP BY chain
ORDER BY hours_behind DESC
LIMIT 50;
```

### 4. Per-batch row count validation

```sql
-- Compare unified vs Gold source for a specific chain
-- Replace <CHAIN> with the chain name (e.g., 'unichain')
WITH gold AS (
    SELECT COUNT(*) AS gold_count
    FROM GOLD.<CHAIN>.FACT_EVENTS  -- adjust table name per chain
),
unified AS (
    SELECT COUNT(*) AS unified_count
    FROM GOLD.EVM.FACT_EVENTS
    WHERE chain = '<CHAIN>'
)
SELECT
    gold.gold_count,
    unified.unified_count,
    gold.gold_count - unified.unified_count AS row_difference,
    ROUND((unified.unified_count / NULLIF(gold.gold_count, 0)) * 100, 4) AS pct_coverage
FROM gold, unified
LIMIT 1;
```

### 5. Cross-fact-type completeness check

```sql
-- Verify all four fact types have data for newly enabled chains
SELECT
    'events' AS fact_type, chain, COUNT(*) AS row_count
FROM GOLD.EVM.FACT_EVENTS
WHERE chain IN ('<CHAIN1>', '<CHAIN2>')
GROUP BY chain
UNION ALL
SELECT
    'transactions', chain, COUNT(*)
FROM GOLD.EVM.FACT_TRANSACTIONS
WHERE chain IN ('<CHAIN1>', '<CHAIN2>')
GROUP BY chain
UNION ALL
SELECT
    'blocks', chain, COUNT(*)
FROM GOLD.EVM.FACT_BLOCKS
WHERE chain IN ('<CHAIN1>', '<CHAIN2>')
GROUP BY chain
UNION ALL
SELECT
    'traces', chain, COUNT(*)
FROM GOLD.EVM.FACT_TRACES
WHERE chain IN ('<CHAIN1>', '<CHAIN2>')
GROUP BY chain
ORDER BY chain, fact_type
LIMIT 100;
```

---

## Aggregate Statistics

| Metric | Value |
|--------|-------|
| Total chains | 28 |
| Already enabled | 2 (Ethereum, Linea) |
| Day 1 batch (pending build) | 7 |
| Validated, scheduled (Days 2-7+) | 13 |
| Pending validation | 5 (Berachain, Optimism, Plasma, Tron, Worldchain) |
| Blocked | 1 (Gnosis) |
| Total FACT_EVENTS rows (all chains) | ~155,817,167,392 |
| Currently in unified tables | ~7,178,963,668 (Ethereum + Linea) |
