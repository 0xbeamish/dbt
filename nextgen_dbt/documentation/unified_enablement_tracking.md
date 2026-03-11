# NextGen EVM Unified Table Enablement Rollout

## Summary

This document tracks the progressive enablement of all EVM chains into the NextGen unified tables (`FACT_EVENTS`, `FACT_TRANSACTIONS`, `FACT_BLOCKS`, `FACT_TRACES`). The unified tables aggregate Gold-layer data from each chain into a single queryable interface per fact type.

**Approach:** Two-axis rollout — chains are tiered by `FACT_EVENTS` row count (small first), and fact types are progressively expanded (events → blocks + transactions → traces). Traces require case-by-case evaluation against legacy usage before enablement.

**Current state (as of 2026-03-10):**
- **12 chains** verified for events (9 Day 1 + 3 Day 2) — all at 100% Gold match
- **9 chains** verified for blocks + transactions (Day 1) — all at 100% Gold match
- **3 PRs queued** to enable all remaining chains (Days 3-5+), completing the events + blocks + transactions rollout
- After full merge chain: **27/28 chains** enabled (only Gnosis blocked)
- Traces not yet started — separate rollout phase

---

## Enablement Tracking Table

**Status legend:**
- :white_check_mark: = Enabled and verified in unified tables
- :hourglass: = Enabled in config, pending build
- -- = Not yet enabled in unified tables
- N/A = No Gold model exists for this chain/fact type
- :x: = Blocked

### Verified (events + blocks + transactions confirmed)

| Chain | Events | Blocks | Transactions | Traces | Events Rows | Notes |
|-------|--------|--------|--------------|--------|-------------|-------|
| Ethereum | :white_check_mark: | :white_check_mark: | :white_check_mark: | :white_check_mark: | 6,398M | Reference implementation |
| Linea | :white_check_mark: | :white_check_mark: | :white_check_mark: | :white_check_mark: | 788M | Txns low (1.26M) — Goldsky ingestion issue |
| Abstract | :white_check_mark: | :white_check_mark: | :white_check_mark: | N/A | 1,120M | Day 1 |
| Codex | :white_check_mark: | :white_check_mark: | :white_check_mark: | -- | 50K | Day 1 |
| Ink | :white_check_mark: | :white_check_mark: | :white_check_mark: | -- | 242M | Day 1 |
| Plume | :white_check_mark: | :white_check_mark: | :white_check_mark: | N/A | 208M | Day 1 |
| Soneium | :white_check_mark: | :white_check_mark: | :white_check_mark: | N/A | 1,154M | Day 1 |
| Story | :white_check_mark: | :white_check_mark: | :white_check_mark: | N/A | 133M | Day 1 |
| Unichain | :white_check_mark: | :white_check_mark: | :white_check_mark: | -- | 415M | Day 1 |

### Verified (events only — blocks/txns pending in PR #3315)

| Chain | Events | Blocks | Transactions | Traces | Events Rows | Notes |
|-------|--------|--------|--------------|--------|-------------|-------|
| HyperEVM | :white_check_mark: | :hourglass: | :hourglass: | -- | 467M | Day 2; blocks/txns in PR #3315 |
| Monad | :white_check_mark: | :hourglass: | :hourglass: | -- | 679M | Day 2; blocks/txns in PR #3315 |
| Tempo | :white_check_mark: | :hourglass: | :hourglass: | N/A | 170K | Day 2; blocks/txns in PR #3315 |

### PR #3315 — Day 3 (events + blocks + transactions)

| Chain | Events | Blocks | Transactions | Traces | Events Rows | Notes |
|-------|--------|--------|--------------|--------|-------------|-------|
| Avalanche | :hourglass: | :hourglass: | :hourglass: | -- | 2,855M | |
| Sei | :hourglass: | :hourglass: | :hourglass: | -- | 1,618M | |
| Sonic | :hourglass: | :hourglass: | :hourglass: | -- | 1,220M | |

### PR #3316 — Day 4 (events + blocks + transactions)

| Chain | Events | Blocks | Transactions | Traces | Events Rows | Notes |
|-------|--------|--------|--------------|--------|-------------|-------|
| Tron | :hourglass: | :hourglass: | :hourglass: | N/A | 4,818M | 13B txns — largest single backfill |
| Kaia | :hourglass: | :hourglass: | :hourglass: | -- | 3,989M | |
| ZkSync | :hourglass: | :hourglass: | :hourglass: | -- | 3,067M | |
| Berachain | :hourglass: | :hourglass: | :hourglass: | N/A | 2,470M | |
| Plasma | :hourglass: | :hourglass: | :hourglass: | -- | 865M | |

### PR #3317 — Day 5+ (events + blocks + transactions)

| Chain | Events | Blocks | Transactions | Traces | Events Rows | Notes |
|-------|--------|--------|--------------|--------|-------------|-------|
| BSC | :hourglass: | :hourglass: | :hourglass: | -- | 44,892M | Largest chain by events |
| Polygon | :hourglass: | :hourglass: | :hourglass: | -- | 40,080M | |
| Base | :hourglass: | :hourglass: | :hourglass: | -- | 22,002M | |
| Worldchain | :hourglass: | :hourglass: | :hourglass: | -- | 7,050M | |
| Arbitrum | :hourglass: | :hourglass: | :hourglass: | -- | 6,948M | |
| Optimism | :hourglass: | :hourglass: | :hourglass: | -- | 6,820M | |
| Celo | :hourglass: | :hourglass: | :hourglass: | -- | 5,720M | |

### Blocked

| Chain | Events | Blocks | Transactions | Traces | Notes |
|-------|--------|--------|--------------|--------|-------|
| Gnosis | :x: | :x: | :x: | :x: | No Gold models exist |

---

## Merge Order & Estimated Backfill

| PR | Chains | Events | Blocks | Transactions | Total |
|----|--------|--------|--------|--------------|-------|
| #3315 (Day 3) | 6 (3 new + 3 blocks/txns) | 5,694M | 361M | 2,399M | ~8.5B |
| #3316 (Day 4) | 5 | 15,209M | 394M | 16,789M | ~32.4B |
| #3317 (Day 5+) | 7 | 133,512M | 888M | 29,694M | ~164.1B |

Merge sequentially. Each PR touches different lines in `evm_chains_config.sql` — no conflicts expected.

---

## Rollout History

### Day 1 — Sunday, Mar 9 :white_check_mark:
- **Chains:** Abstract, Codex, Ink, Plume, Soneium, Story, Unichain (+ Ethereum, Linea full-refreshed)
- **Fact types:** Events first, then blocks + transactions (PR #3312)
- **Result:** All 9 chains verified at 100% Gold match across all 3 fact types
- Dagster incremental caught up at 7am UTC (~6 min)

### Day 2 — Monday, Mar 10 :white_check_mark:
- **Chains:** HyperEVM, Monad, Tempo — events only
- **PR:** #3310 (merged) — also fixed post_hook `{{ this }}` resolution bug
- **Result:** All 3 chains verified at 100% Gold match for events
- Blocks + transactions queued in PR #3315

### Day 3 — Monday, Mar 10 (ahead of schedule) :hourglass:
- **PR #3315:** Sonic, Sei, Avalanche (events + blocks + txns) + Day 2 blocks/txns
- **PR #3316:** ZkSync, Kaia, Berachain, Plasma, Tron (events + blocks + txns)
- **PR #3317:** Arbitrum, Base, BSC, Celo, Optimism, Polygon, Worldchain (events + blocks + txns)
- All 3 PRs queued, ready to merge sequentially

---

## Traces Rollout (Future Phase)

Traces are the largest fact type — often 10-50x events volume. Total traces across all chains with Gold models: **~750B+ rows**. This requires a dedicated rollout strategy.

### Traces volume by chain (Gold row counts)

| Chain | Traces Rows | Ratio to Events |
|-------|-------------|-----------------|
| Base | 135,444M | 6.2x |
| BSC | 114,788M | 2.6x |
| Polygon | 80,736M | 2.0x |
| Optimism | 52,086M | 7.6x |
| ZkSync | 48,448M | 15.8x |
| Arbitrum | 39,170M | 5.6x |
| Worldchain | 31,295M | 4.4x |
| Kaia | 25,482M | 6.4x |
| Celo | 20,796M | 3.6x |
| Plasma | 13,660M | 15.8x |
| Avalanche | 10,592M | 3.7x |
| Sonic | 7,443M | 6.1x |
| Sei | 5,359M | 3.3x |
| Ethereum | (already enabled) | -- |
| Linea | (already enabled) | -- |

Chains without traces Gold models: Abstract, Berachain, Plume, Soneium, Story, Tempo, Tron.

### Downstream Consumer Analysis

Two categories of traces consumers exist:

**1. NextGen unified consumer:**
- `fact_evm_native_transfers` — reads from unified `fact_evm_traces` to detect native token transfers (ETH, MATIC, AVAX, etc.) across all chains. This is the primary driver — without traces, native transfer analytics are incomplete for that chain.

**2. Legacy consumers** (read from Flipside/Goldsky source tables directly, NOT the unified layer):

| Chain | # Models | Protocols & Use Cases |
|-------|----------|----------------------|
| Ethereum | 7 | Maker (4: liquidation accounting, vest create/yank, gem join addresses), Rocketpool (smoothing pool fees), Liquity V1 (TVL via native transfers), Staking deposits (depositor identification), Across V1 (bridge L1 token lookup) |
| Arbitrum | 2 | GMX V2 (market-to-underlying token mapping via trace input decoding), Robinhood (factory CREATE2 token deployments) |
| Base | 2 | Aerodrome (swap fee decoding from CLFactory traces), Contract deployments (Artemis Wrapped aggregate) |
| Avalanche | 1 | GMX V2 (market-to-underlying token mapping) |
| BSC | 1 | Four Meme (daily token graduation count from factory traces) |
| Celo | 2 | MiniPay registered addresses (Tether/Iceberg — registerAccount() trace decoding), EZ traces view |

**Chains with zero legacy trace consumers:** Optimism, Polygon, Worldchain, Kaia, ZkSync, Plasma, Sonic, Sei, HyperEVM, Monad, Ink, Unichain, Codex.

**Key insight:** Legacy models consume chain-specific Flipside source tables directly. When these protocols migrate to NextGen, they'll need traces in the unified layer. Meanwhile, `fact_evm_native_transfers` needs traces for every chain regardless of legacy consumers.

### Recommended Traces Strategy

**Priority axis 1 — Native transfers (all chains):** Every chain needs traces in unified for `fact_evm_native_transfers` to work. This is volume-driven — tier by traces row count.

**Priority axis 2 — Legacy protocol migration (6 chains):** Ethereum, Arbitrum, Base, Avalanche, BSC, Celo have legacy protocol models that will need traces when migrated. These chains should be prioritized within their volume tier.

**Tier 1 — Small traces (< 10B rows) — Enable first:**

| Chain | Traces Rows | Legacy Consumers | Priority |
|-------|-------------|------------------|----------|
| Sei | 5,359M | None | Native transfers only |
| Sonic | 7,443M | None | Native transfers only |
| Ink | (in Gold) | None | Native transfers only |
| Codex | (in Gold) | None | Native transfers only |
| Unichain | (in Gold) | None | Native transfers only |
| HyperEVM | (in Gold) | None | Native transfers only |
| Monad | (in Gold) | None | Native transfers only |

**Tier 2 — Medium traces (10-30B rows):**

| Chain | Traces Rows | Legacy Consumers | Priority |
|-------|-------------|------------------|----------|
| Avalanche | 10,592M | GMX V2 (1 model) | **Higher** — protocol migration |
| Plasma | 13,660M | None | Native transfers only |
| Celo | 20,796M | MiniPay, EZ view (2 models) | **Higher** — protocol migration |
| Kaia | 25,482M | None | Native transfers only |

**Tier 3 — Large traces (30B+ rows):**

| Chain | Traces Rows | Legacy Consumers | Priority |
|-------|-------------|------------------|----------|
| Arbitrum | 39,170M | GMX V2, Robinhood (2 models) | **Higher** — protocol migration |
| ZkSync | 48,448M | None | Native transfers only |
| Optimism | 52,086M | None | Native transfers only |
| Polygon | 80,736M | None | Native transfers only |
| BSC | 114,788M | Four Meme (1 model) | Protocol migration |
| Base | 135,444M | Aerodrome, contract deploy (2 models) | **Higher** — protocol migration |

**Ethereum:** Already enabled — 7 legacy consumers (Maker, Rocketpool, Liquity, Across, staking) will migrate against unified layer.

**N/A for traces:** Abstract, Berachain, Plume, Soneium, Story, Tempo, Tron (no traces Gold models).

### Operational Considerations

- **Warehouse sizing:** Traces MERGE is significantly heavier than events. Plan for 2XL or 4XL warehouses for initial backfills, especially Tier 3.
- **Separate Dagster schedule:** Traces backfills should not block the events/blocks/transactions incremental cadence. Consider a separate job group or manual trigger.
- **Base (135B) + BSC (115B) alone are ~250B rows** — may need dedicated overnight runs, one chain at a time.
- **Tier 1 is low-risk, high-value:** Small chains can be batch-enabled quickly and validate the traces unified pipeline at scale before tackling the big ones.

---

## Key Fixes Applied

### Post_hook `{{ this }}` Resolution Bug (PR #3310)
- **Issue:** Bare macro calls in `post_hook=[set_clustering_key(...)]` evaluate `{{ this }}` at parse time, resolving to profile defaults (`PC_DBT_DB.PROD`) instead of model config (`GOLD.EVM`)
- **Fix:** Changed to string-wrapped syntax `post_hook=["{{ set_clustering_key(...) }}"]` across 7 files
- **Root cause:** dbt-core issues #3985, #7237, #10148

### Linea Transactions Ingestion Gap
- Gold table has only 1.26M transactions despite 788M events and 29.6M blocks
- Verified consistent through all layers (Landing → RAW → Bronze → Gold → Unified)
- Root cause: Goldsky ingestion pipe under-delivering for Linea transactions
- Not a dbt issue — requires data engineering investigation

---

## Verification Queries

### Row count by chain (any fact type)

```sql
SELECT chain, COUNT(*) AS row_count
FROM GOLD.EVM.FACT_<TYPE>
GROUP BY chain
ORDER BY row_count DESC
LIMIT 50;
```

### Gold vs unified comparison

```sql
SELECT 'gold' AS src, COUNT(*) AS cnt FROM GOLD.<CHAIN>.FACT_<TYPE>
UNION ALL
SELECT 'unified', COUNT(*) FROM GOLD.EVM.FACT_<TYPE> WHERE chain = '<chain>'
LIMIT 10;
```

### Cross-fact-type completeness

```sql
SELECT 'events' AS fact_type, chain, COUNT(*) AS row_count
FROM GOLD.EVM.FACT_EVENTS WHERE chain IN ('<CHAIN1>', '<CHAIN2>') GROUP BY chain
UNION ALL
SELECT 'transactions', chain, COUNT(*)
FROM GOLD.EVM.FACT_TRANSACTIONS WHERE chain IN ('<CHAIN1>', '<CHAIN2>') GROUP BY chain
UNION ALL
SELECT 'blocks', chain, COUNT(*)
FROM GOLD.EVM.FACT_BLOCKS WHERE chain IN ('<CHAIN1>', '<CHAIN2>') GROUP BY chain
ORDER BY chain, fact_type
LIMIT 100;
```

---

## Aggregate Statistics

| Metric | Value |
|--------|-------|
| Total chains | 28 |
| Enabled for events + blocks + txns | 12 verified + 15 pending (3 PRs) |
| Enabled for traces | 2 (Ethereum, Linea) |
| Blocked | 1 (Gnosis — no Gold models) |
| Total events rows (all chains) | ~155.8B |
| Total traces rows (all chains) | ~750B+ |
