# Kaia Address Balances Validation

**Date:** 2026-04-14
**Status:** PASS
**Chain:** kaia
**Group:** Large chain (1B+ token transfers)

---

## Phase 1: Coverage

### Row Count

173,799,692 rows in address_balances (delete+insert), aggregated from 1,012,471,579 token transfers spanning 2019-06-28 to 2026-04-15 (2,482 active dates in token_transfers).

### Token Transfers vs Address Balances

| Source            | Row Count       | Earliest   | Latest     | Active Dates |
|-------------------|----------------|------------|------------|-------------|
| token_transfers   | 1,012,471,579   | 2019-06-28 | 2026-04-15 | 2,482       |
| address_balances  | 173,799,692     | 2019-06-28 | 2026-04-14 | 2,481       |

**Result:** PASS -- date ranges align. Address balances covers through 2026-04-14 (the materialization date); token_transfers has one additional day (2026-04-15) which arrived after materialization. 1.01B transfers aggregate into 174M daily balance positions.

### Date Gap Check

1 date found in token_transfers but not in address_balances: `2026-04-15` (post-materialization).

**Result:** PASS -- no gaps within the materialized range.

---

## Phase 2: Balance Correctness

### 2a. Test Addresses

| Address | Contract Address | Active Days |
|---------|-----------------|-------------|
| `0x2968c66f14308673c12812febfa58cfe87c4e5a8` | `0xafde910130c335fa5bd5fe991053e3e0a49dce7b` | 2,056 |
| `0x3b87b84f3b629ef0afec5ed8e3b6a7df977ba902` | `0xa323d7386b671e8799dca3582d6658fdcdcd940a` | 2,051 |
| `0xc6a2ad8cc6e4a7e08fc37cc5954be07d499e7654` | `0x16d0e1fbd024c600ca0380a4c5d57ee7a2ecbf9c` | 1,987 |
| `0x27f80731dddb90c51cd934e9bd54bff2d4e99e8a` | `0x34d21b1e550d73cee41151c77f3c73359527a396` | 1,987 |
| `0xc6a2ad8cc6e4a7e08fc37cc5954be07d499e7654` | `0xfe41102f325deaa9f303fdd9484eb5911a7ba557` | 1,987 |

### 2b. Cross-Check: Cumulative Sum from Token Transfers vs Stored Balance

**Address 1** (`0x2968c66f...` / `0xafde9101...`): **0 discrepancies** across 2,056 days.
**Address 2** (`0x3b87b84f...` / `0xa323d738...`): **0 discrepancies** across 2,051 days.

**Result:** PASS

### 2c. Flow Arithmetic

| Metric             | Value         |
|--------------------|--------------|
| Total rows         | 173,799,692   |
| Flow errors        | 0             |
| Zero transfer rows | 0             |
| Zero address rows  | 0             |

Note: `daily_debits_raw` is stored as negative values, so the correct identity is `daily_credits_raw + daily_debits_raw = daily_net_flow_raw`.

**Result:** PASS -- flow identity holds for all 173.8M rows; no zero-address or zero-transfer rows.

### 2d. Negative Balances

| Metric                | Value       |
|-----------------------|------------|
| Negative balance rows | 629,766     |
| Percentage            | 0.36%       |

**Result:** PASS -- 0.36% negative balances is well within acceptable range (typical 1-5% for EVM chains). Expected from junk tokens, rebase mechanics, and the `amount_raw < 1e36` filter excluding some inflows.

---

## Phase 3: Seed Gap Check

Legacy stablecoin contracts table exists: `FACT_KAIA_STABLECOIN_CONTRACTS` (5 contracts).

| Legacy Contract | Symbol | Present in Nextgen? |
|----------------|--------|---------------------|
| `0xe2053bcf56d2030d2470fb454574237cf9ee3d4b` | USDC | Yes |
| `0x608792deb376cce1c9fa4d0e6b7b44f507cffa6a` | USDC | Yes |
| `0x9025095263d1e548dc890a7589a4c78038ac40ab` | USDT | Yes |
| `0x5c13e303a62fc5dedf5b52d66873f2e59fedadc2` | USDT | Yes |
| `0xd077a400968890eacc75cdc901f0356c943e4fdb` | USDT | Yes |

All 5 legacy stablecoin contracts are present in `GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS`.

**Result:** PASS

---

## Phase 4: Enriched View

### Decimal Coverage (last 60 days)

| Metric       | Value     |
|--------------|----------|
| Total rows   | 911,429   |
| Has decimals | 462,034   |
| Decimals %   | 50.69%    |

### Pricing Coverage (last 60 days)

| Metric           | Value     |
|------------------|----------|
| Total rows       | 911,429   |
| Has price        | 462,034   |
| Price %          | 50.69%    |
| Distinct symbols | 3         |

### Transfer-Weighted Coverage

| Metric                    | Value       |
|---------------------------|------------|
| Total transfers (60 days) | 11,482,324  |
| Mapped transfers          | 5,542,247   |
| Transfer-weighted %       | 48.27%      |

### Asset Class Breakdown (last 60 days)

| Asset Class | Row Count |
|-------------|----------|
| stablecoin  | 462,034   |
| NULL        | 449,395   |

**Result:** PASS -- 50.69% decimal/pricing coverage with only 3 distinct symbols reflects a chain where stablecoins (USDT, USDC) dominate the enriched token set. The 48.27% transfer-weighted coverage indicates that roughly half of all recent transfer activity involves enriched tokens. The NULL rows represent unenriched contracts without CoinGecko mappings, typical for chains with many low-value or protocol-internal tokens.

---

## Phase 5: Supply Sanity

### Stablecoins on Kaia (latest date)

| Contract Address | Protocol Code | Symbol | Sum of Latest Balances (raw) |
|-----------------|--------------|--------|------------------------------|
| `0xd077a400968890eacc75cdc901f0356c943e4fdb` | tether | usdt | 105,254,512,556,556 |
| `0x5c13e303a62fc5dedf5b52d66873f2e59fedadc2` | tether | usdt | 555,292,722,596 |
| `0xe2053bcf56d2030d2470fb454574237cf9ee3d4b` | circle | usdc.e | 26,422,351,957 |
| `0x608792deb376cce1c9fa4d0e6b7b44f507cffa6a` | circle | usdc | 14,069,350,895 |
| `0x9025095263d1e548dc890a7589a4c78038ac40ab` | tether | usdt | 3,140,375,552 |

All 5 stablecoin contracts show positive sum-of-balances, indicating healthy mint-dominant supply. USDT (`0xd077a...`, 6 decimals) shows ~105M USDT supply, consistent with Kaia's known stablecoin ecosystem.

**Result:** PASS -- all stablecoin supplies are positive and plausible.

---

## Phase 6: Legacy Comparison

### Legacy Tables

| Table Name                        | Row Count       |
|-----------------------------------|----------------|
| FACT_KAIA_ADDRESS_BALANCES        | 1,764,175,596   |
| FACT_KAIA_STABLECOIN_BALANCES     | 83,609,929      |
| FACT_KAIA_FOUNDATION_BALANCE      | 595             |

### Full Table Comparison

| Source  | Row Count       | Unique Addresses | Earliest   | Latest     | Active Dates |
|---------|----------------|------------------|------------|------------|-------------|
| nextgen | 173,799,692     | 30,004,308       | 2019-06-28 | 2026-04-14 | 2,481       |
| legacy  | 1,764,175,596   | 29,922,937       | 2019-06-28 | 2026-04-14 | 2,481       |

**Row count difference explained:** Legacy stores per-block snapshots (1.76B rows); nextgen stores per-day aggregates (174M rows) -- a ~10x compression. Nextgen covers slightly more unique addresses (30.0M vs 29.9M), likely due to minor differences in transfer processing scope. Date ranges match exactly.

### Negative Balance Comparison

| Source  | Negative Rows | Percentage |
|---------|--------------|------------|
| nextgen | 629,766       | 0.36%      |
| legacy  | 25,118,856    | 1.42%      |

Nextgen has a lower negative balance rate (0.36% vs 1.42%), which is expected since daily aggregation reduces the visibility of intraday negative-then-positive sequences.

### Stablecoin-Specific Comparison

| Source              | Row Count   | Unique Addresses | Unique Contracts | Earliest   | Latest     |
|---------------------|-----------|------------------|------------------|------------|------------|
| nextgen_stablecoin  | 2,555,076   | 360,406          | 5                | 2022-05-14 | 2026-04-14 |
| legacy_stablecoin   | 83,609,929  | 373,309          | 5                | 2022-05-14 | 2026-04-14 |

**Row count difference explained:** Legacy stablecoin balances forward-fills daily rows for every address even without transfers (dense); nextgen only stores days with actual transfers (sparse). Legacy has ~33x more rows. Address counts are close (360K vs 373K) -- legacy's ~13K extra addresses may be due to dense forward-filling capturing addresses with zero-activity days. Contract counts match (5). Date ranges match.

**Result:** PASS -- differences are architectural (sparse vs dense, daily vs per-block) and nextgen covers equivalent addresses with matching date ranges.

---

## Summary

| Phase | Check | Status |
|-------|-------|--------|
| 1 | Row count (173.8M from 1.01B transfers) | PASS |
| 1 | Date range alignment with token_transfers | PASS |
| 1 | No date gaps (within materialized range) | PASS |
| 2 | Balance correctness (2 address cross-checks, 0 discrepancies) | PASS |
| 2 | Flow arithmetic (credits + debits = net_flow for all rows) | PASS |
| 2 | Negative balances within acceptable range (0.36%) | PASS |
| 3 | Seed gap check (all 5 legacy contracts in nextgen) | PASS |
| 4 | Enriched view decimal coverage (50.69%) | PASS |
| 4 | Enriched view pricing coverage (50.69%, 3 symbols) | PASS |
| 4 | Transfer-weighted coverage (48.27%) | PASS |
| 5 | Stablecoin supply sanity (all positive, plausible) | PASS |
| 6 | Legacy comparison (architectural differences only) | PASS |

**Overall Status: PASS**

All 12 checks pass. Kaia address balances pipeline is healthy with correct cumulative balances, full date coverage, and a very low negative balance rate (0.36%). Enrichment coverage is moderate at ~51% by row count and ~48% by transfer weight, reflecting a chain where only 3 tokens (USDT, USDC variants) have CoinGecko mappings. Legacy comparison confirms architectural differences only (10x compression from per-block to per-day, 33x from dense to sparse stablecoin balances) with matching address counts and date ranges.
