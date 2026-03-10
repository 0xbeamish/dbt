# NextGen EVM Unified Table Enablement Rollout

## Summary

This document tracks the progressive enablement of all EVM chains into the NextGen unified tables (`FACT_EVENTS`, `FACT_TRANSACTIONS`, `FACT_BLOCKS`, `FACT_TRACES`). The unified tables aggregate Gold-layer data from each chain into a single queryable interface per fact type.

**Approach:** Two-axis rollout — chains are tiered by `FACT_EVENTS` row count (small first), and fact types are progressively expanded (events → blocks + transactions → traces). Traces require case-by-case evaluation against legacy usage before enablement.

**Current state (as of 2026-03-10):**
- **11 chains** enabled for events (Ethereum, Linea + 7 Day 1 chains + HyperEVM, Tempo, Monad from Day 2)
- Ethereum and Linea fully enabled across all four fact types
- Day 1 chains (7) adding blocks + transactions (this PR)
- Post_hook `{{ this }}` resolution bug fixed (PR #3310) — all unified models now use string-wrapped syntax
- Gnosis blocked pending Gold model completion

---

## Enablement Tracking Table

**Column meaning:** Each fact type column shows the chain's **unified table enablement status** (whether data flows into `GOLD.EVM.FACT_*`). This is distinct from Gold model availability, which is tracked in `evm_chains_config.sql` via the `available_facts` field.

**Status legend:**
- :white_check_mark: = Enabled and verified in unified tables
- :hourglass: = Enabled in config, pending initial build
- -- = Not yet enabled in unified tables
- N/A = No Gold model exists for this chain/fact type
- :x: = Blocked

### Already Enabled (Verified)

| Chain | Tier | Events Rows | Events | Transactions | Blocks | Traces | Notes |
|-------|------|-------------|--------|--------------|--------|--------|-------|
| Ethereum | Large | 6,391,893,944 | :white_check_mark: | :white_check_mark: | :white_check_mark: | :white_check_mark: | Reference implementation |
| Linea | Medium | 787,069,724 | :white_check_mark: | :white_check_mark: | :white_check_mark: | :white_check_mark: | |
| Abstract | Medium | 1,117,484,156 | :white_check_mark: | :hourglass: | :hourglass: | N/A | Day 1 events verified; blocks+txns pending build |
| Codex | Small | 50,429 | :white_check_mark: | :hourglass: | :hourglass: | -- | Day 1 events verified; blocks+txns pending build; traces available |
| Ink | Small | 241,062,291 | :white_check_mark: | :hourglass: | :hourglass: | -- | Day 1 events verified; blocks+txns pending build; traces available |
| Plume | Small | 207,652,812 | :white_check_mark: | :hourglass: | :hourglass: | N/A | Day 1 events verified; blocks+txns pending build |
| Soneium | Medium | 1,150,945,991 | :white_check_mark: | :hourglass: | :hourglass: | N/A | Day 1 events verified; blocks+txns pending build |
| Story | Small | 132,951,494 | :white_check_mark: | :hourglass: | :hourglass: | N/A | Day 1 events verified; blocks+txns pending build |
| Unichain | Small | 413,406,275 | :white_check_mark: | :hourglass: | :hourglass: | -- | Day 1 events verified; blocks+txns pending build; traces available |
| HyperEVM | Small | 465,891,940 | :hourglass: | -- | -- | -- | Day 2 events enabled (PR #3310); pending build |
| Monad | Medium | 671,942,363 | :hourglass: | -- | -- | -- | Day 2 events enabled (PR #3310); pending build |
| Tempo | Small | 167,061 | :hourglass: | -- | -- | N/A | Day 2 events enabled (PR #3310); pending build |

### Large Tier (5B+ events rows) — Not Yet Enabled

| Chain | Tier | Events Rows | Events | Transactions | Blocks | Traces | Notes |
|-------|------|-------------|--------|--------------|--------|--------|-------|
| BSC | Large | 44,830,089,985 | -- | -- | -- | -- | Largest chain by events volume |
| Polygon | Large | 39,944,185,672 | -- | -- | -- | -- | |
| Base | Large | 21,905,184,767 | -- | -- | -- | -- | |
| Worldchain | Large | 7,038,319,207 | -- | -- | -- | -- | |
| Arbitrum | Large | 6,936,274,663 | -- | -- | -- | -- | |
| Optimism | Large | 6,806,047,633 | -- | -- | -- | -- | |
| Celo | Large | 5,707,784,959 | -- | -- | -- | -- | |

### Medium Tier (500M-5B events rows) — Not Yet Enabled

| Chain | Tier | Events Rows | Events | Transactions | Blocks | Traces | Notes |
|-------|------|-------------|--------|--------------|--------|--------|-------|
| Tron | Medium | 4,818,454,637 | -- | -- | -- | N/A | No traces Gold table |
| Kaia | Medium | 3,988,146,927 | -- | -- | -- | -- | |
| ZkSync | Medium | 3,066,849,650 | -- | -- | -- | -- | |
| Avalanche | Medium | 2,846,817,792 | -- | -- | -- | -- | |
| Berachain | Medium | 2,470,469,594 | -- | -- | -- | N/A | Traces deferred |
| Sei | Medium | 1,614,052,934 | -- | -- | -- | -- | |
| Sonic | Medium | 1,219,227,845 | -- | -- | -- | -- | |
| Plasma | Medium | 864,924,217 | -- | -- | -- | -- | |

### Blocked

| Chain | Tier | Events Rows | Events | Transactions | Blocks | Traces | Notes |
|-------|------|-------------|--------|--------------|--------|--------|-------|
| Gnosis | - | 0 | :x: | :x: | :x: | :x: | BLOCKED - needs Gold build first |

---

## Rollout History

### Day 1 - Sunday, Mar 9 :white_check_mark:
**Batch:** 7 Small + low-Medium chains — events only
- Codex, Ink, Plume, Story, Unichain (Small); Abstract, Soneium (Medium)
- Also full-refreshed Ethereum + Linea (existing chains)
- **Total events rows added:** ~3,263,551,608
- **Result:** All 9 chains verified at 100% row match against Gold tables
- Dagster incremental ran successfully at 7am UTC (~6 min)

### Day 2 - Monday, Mar 10 :white_check_mark:
**Batch:** Remaining Small/Medium chains — events only
- HyperEVM, Tempo, Monad
- **Total events rows added:** ~1,138,001,364
- **PR:** #3310 (merged) — also fixed post_hook `{{ this }}` resolution bug across 7 model files
- **Pending:** Dagster deploy + initial build for these 3 chains

### Day 2 (follow-up) - Monday, Mar 10 :hourglass:
**Batch:** Blocks + transactions for Day 1 chains
- Abstract, Codex, Ink, Plume, Soneium, Story, Unichain
- **Estimated rows:** ~232.6M blocks + ~1,656.9M transactions
- **Traces intentionally excluded** — requires case-by-case legacy usage evaluation
- Chains with traces available but not enabled: Codex, Ink, Unichain

---

## Upcoming Rollout Plan

### Day 3 - Tuesday, Mar 11
**Events batch:** Medium chains — lower half
- Sonic, Sei, Avalanche
- **Total events rows:** ~5,680,098,571
- **Also:** blocks + transactions for Day 2 chains (HyperEVM, Monad, Tempo) if Day 2 verified

### Day 4 - Wednesday, Mar 12
**Events batch:** Medium chains — upper half
- ZkSync, Kaia
- **Total events rows:** ~7,054,996,577
- **Also:** blocks + transactions scale-out for verified chains

### Day 5 - Thursday, Mar 13
**Events batch:** Large chains — lower half
- Celo, Arbitrum
- **Total events rows:** ~12,644,059,622

### Day 6 - Friday, Mar 14
**Events batch:** Large chains — upper half
- Base
- **Total events rows:** ~21,905,184,767

### Day 7+ - Saturday, Mar 15+
**Events batch:** Largest chains
- Polygon, BSC
- **Total events rows:** ~84,774,275,657
- May need warehouse upsizing for initial full-refresh catch-up

### Pending Validation (slotted when validated)
- Berachain (Medium, 2.5B events) — slot into Day 3 or Day 4
- Optimism (Large, 6.8B events) — slot into Day 5
- Plasma (Medium, 865M events) — slot into Day 3
- Tron (Medium, 4.8B events) — slot into Day 4
- Worldchain (Large, 7.0B events) — slot into Day 6

---

## Traces Enablement Strategy

Traces are the largest and most expensive fact type. Enablement requires:
1. **Proven downstream use case** — verify legacy code actually consumes traces for this chain
2. **Gold model quality** — ensure trace data is complete and correct
3. **Warehouse sizing** — traces tables can be 10x events volume

Chains with traces available (Gold model exists) but not yet enabled:
- Codex, Ink, Unichain (Day 1 chains)
- HyperEVM, Monad (Day 2 chains)
- All Large/Medium tier chains with traces in `available_facts`

---

## Key Fixes Applied

### Post_hook `{{ this }}` Resolution Bug (PR #3310)
- **Issue:** Bare macro calls in `post_hook=[set_clustering_key(...)]` evaluate `{{ this }}` at parse time, resolving to profile defaults (`PC_DBT_DB.PROD`) instead of model config (`GOLD.EVM`)
- **Fix:** Changed to string-wrapped syntax `post_hook=["{{ set_clustering_key(...) }}"]` across 7 files
- **Affected models:** fact_evm_blocks, fact_evm_events, fact_evm_traces, fact_evm_transactions, fact_evm_decoded_events, fact_evm_standardized_token_transfers, fact_evm_token_transfers
- **Root cause:** dbt-core issues #3985, #7237, #10148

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
-- Verify all enabled fact types have data for newly enabled chains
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
| Enabled for events | 12 (2 existing + 7 Day 1 + 3 Day 2) |
| Enabled for blocks + transactions | 2 existing + 7 pending build |
| Enabled for traces | 2 (Ethereum, Linea only) |
| Not yet enabled | 15 |
| Blocked | 1 (Gnosis) |
| Total FACT_EVENTS rows (all chains) | ~155,817,167,392 |
| Currently in unified events | ~10,580,515,032 (9 Day 1 chains + ~1.1B Day 2 pending) |
