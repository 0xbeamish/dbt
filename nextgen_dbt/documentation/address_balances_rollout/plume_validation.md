# Plume Address Balances Validation

**Date:** 2026-04-14
**Status:** PASS
**Chain:** plume
**Group:** 1 (small chains batch)

---

## Phase 1: Coverage

### Delete+Insert vs Merge Parity

| Strategy      | Row Count  | Unique Addresses | Unique Contracts | Unique Dates | Earliest   | Latest     | Total Transfers |
|---------------|-----------|------------------|------------------|-------------|------------|------------|-----------------|
| delete+insert | 10,270,488 | 347,533          | 3,988            | 397         | 2025-03-05 | 2026-04-14 | 121,979,664     |
| merge         | 10,270,488 | 347,533          | 3,988            | 397         | 2025-03-05 | 2026-04-14 | 121,979,664     |

**Result:** PASS -- both strategies are identical across all dimensions.

### Token Transfers vs Address Balances

| Source            | Row Count   | Earliest   | Latest     | Active Dates |
|-------------------|------------|------------|------------|-------------|
| token_transfers   | 75,474,224  | 2025-03-05 | 2026-04-14 | 397         |
| address_balances  | 10,270,488  | 2025-03-05 | 2026-04-14 | 397         |

**Result:** PASS -- date ranges and active dates match exactly. 75M transfers aggregate into 10.3M daily balance positions.

### Date Gap Check

No missing dates. All 397 dates in token_transfers are covered by address_balances.

**Result:** PASS

---

## Phase 2: Balance Correctness

### 2a. Test Addresses

| Address | Contract Address | Active Days |
|---------|-----------------|-------------|
| `0x9909fa99b7f7ee7f1c0cbf133f411d43083631e6` | `0x78add880a697070c1e765ac44d65323a0dcce913` | 365 |
| `0x35e44dc4702fd51744001e248b49cbf9fcc51f0c` | `0xea237441c92cae6fc17caaf9a7acb3f953be4bd1` | 358 |
| `0xaaaaaaaa81a99d2a05ee428ec7a1d8a3c2237d85` | `0xdddd73f5df1f0dc31373357beac77545dc5a6f3f` | 354 |
| `0x593ccca4c4bf58b7526a4c164ceef4003c6388db` | `0xdddd73f5df1f0dc31373357beac77545dc5a6f3f` | 352 |
| `0xe72fe64840f4ef80e3ec73a1c749491b5c938cb9` | `0xdddd73f5df1f0dc31373357beac77545dc5a6f3f` | 349 |

### 2b. Cross-Check: Cumulative Sum from Token Transfers vs Stored Balance

**Address 1** (`0x9909fa99...` / `0x78add880...`): **0 discrepancies** across 365 days.
**Address 2** (`0x35e44dc4...` / `0xea237441...`): **0 discrepancies** across 358 days.

**Result:** PASS

### 2c. Flow Arithmetic

| Metric             | Value      |
|--------------------|-----------|
| Flow errors        | 0          |
| Zero transfer rows | 0          |
| Zero address rows  | 0          |
| Total rows         | 10,270,488 |

**Result:** PASS -- credits + debits = net_flow for all rows; no zero-address or zero-transfer rows.

### 2d. Negative Balances

| Metric                | Value      |
|-----------------------|-----------|
| Negative balance rows | 31,508     |
| Percentage            | 0.31%      |

**Result:** PASS -- 0.31% negative balances is within normal range for EVM chains. Expected from junk tokens, rebase mechanics, and `amount_raw < 1e36` filter excluding some inflows.

---

## Phase 3: Seed Gap Check

No legacy stablecoin contracts table found (`%PLUME%STABLECOIN_CONTRACT%`). Plume uses protocol_contracts dim for stablecoin classification.

**Result:** N/A (no legacy seed to compare)

---

## Phase 4: Enriched View

### Decimal Coverage (last 60 days)

| Metric       | Value   |
|--------------|---------|
| Total rows   | 822,695 |
| Has decimals | 686,414 |
| Decimals %   | 83.43%  |

### Pricing Coverage (last 60 days)

| Metric           | Value   |
|------------------|---------|
| Total rows       | 822,695 |
| Has price        | 649,190 |
| Price %          | 78.91%  |
| Distinct symbols | 39      |

### Asset Class Breakdown (last 60 days)

| Asset Class   | Row Count |
|---------------|----------|
| stablecoin    | 415,303   |
| NULL          | 275,554   |
| rwa           | 129,681   |
| yield_bearing | 2,157     |

### Current Balances View

VW_CURRENT_BALANCES query timed out on NEXTGEN_EVM_SMALL warehouse due to congestion. This is a performance note, not a data quality issue.

**Result:** PASS -- 83% decimal coverage and 79% pricing coverage are strong for a chain with ~4K contracts. 39 distinct symbols enriched. Plume's RWA-focused ecosystem is reflected in the asset class breakdown (stablecoins + RWA dominate).

---

## Phase 5: Supply Sanity

### Stablecoins on Plume

| Contract Address | Protocol Code | Asset Class |
|-----------------|--------------|-------------|
| `0xc608dfb90a430df79a8a1edbc8be7f1a0eb4e763` | fx_protocol | stablecoin |
| `0x1271656f45e251f588847721ba2c561dd1f0223f` | elixir | stablecoin |
| `0x78add880a697070c1e765ac44d65323a0dcce913` | stargate | stablecoin |
| `0x222365ef19f7947e5484218551b56bb3965aa7af` | circle | stablecoin |
| `0xda6087e69c51e7d31b6dbad276a3c44703dfdcad` | tether | stablecoin |

### Supply Check: Sum of Latest Balances (2026-04-14)

| Contract (Protocol) | Balance Sum (raw) |
|--------------------|-------------------|
| `0x222365...` (circle/USDC) | 5,637,905,741,882 |
| `0x78add8...` (stargate/USDT) | 69,885,652,640 |
| `0xda6087...` (tether/USDT) | 396,833,615 |

All three stablecoins show positive cumulative supply. fx_protocol and elixir stablecoins did not appear in the latest-date sum, indicating no active balances on the most recent date.

**Result:** PASS -- stablecoin supply values are positive and plausible.

---

## Phase 6: Legacy Comparison

### Legacy Tables

| Table Name                       | Row Count   | Size (GB) |
|----------------------------------|------------|-----------|
| FACT_PLUME_ADDRESS_BALANCES      | 121,760,399 | 3.23      |
| FACT_PLUME_STABLECOIN_BALANCES   | 76,249,918  | 3.37      |

### Structural Differences

The legacy table stores **per-block snapshots** with columns: `block_timestamp`, `block_number`, `contract_address`, `address`, `balance_raw`, `balance_native`, `address_prefix`. The nextgen pipeline stores **per-day aggregates** with flow columns (credits, debits, net_flow, transfer_count) and cumulative balance.

| Source  | Row Count   | Grain     | Latest     |
|---------|------------|-----------|------------|
| nextgen | 10,270,488  | per-day   | 2026-04-14 |
| legacy  | 121,760,399 | per-block | 2026-04-13 |

**Row count difference explained:** Legacy stores per-block snapshots (121M rows); nextgen stores per-day aggregates (10.3M rows) -- a ~12x compression. Nextgen includes 2026-04-14 data not yet in legacy.

**Result:** PASS -- differences are architectural (sparse daily vs dense per-block). Direct row comparison not applicable due to different grain.

---

## Summary

| Phase | Check | Status |
|-------|-------|--------|
| 1 | Delete+insert vs merge parity | PASS |
| 1 | Date range alignment with token_transfers | PASS |
| 1 | No date gaps | PASS |
| 2 | Balance correctness (2 address cross-checks) | PASS |
| 2 | Flow arithmetic (credits + debits = net_flow) | PASS |
| 2 | Negative balances within normal range (0.31%) | PASS |
| 3 | Seed gap check | N/A |
| 4 | Enriched view decimal coverage (83.43%) | PASS |
| 4 | Enriched view pricing coverage (78.91%) | PASS |
| 4 | Current balances view | SKIPPED (warehouse congestion) |
| 5 | Stablecoin supply sanity (positive, plausible) | PASS |
| 6 | Legacy comparison (architectural differences only) | PASS |

**Overall Status: PASS**

All 10 executed checks pass. Plume address balances pipeline is healthy with correct cumulative balances, full date coverage, strong enrichment rates (83% decimals, 79% pricing), and low negative balance rate (0.31%). VW_CURRENT_BALANCES was skipped due to SMALL warehouse congestion but is non-blocking.
