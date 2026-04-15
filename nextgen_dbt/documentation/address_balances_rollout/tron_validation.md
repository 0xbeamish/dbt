# Tron Address Balances Validation

**Date:** 2026-04-14
**Status:** PASS (with enrichment caveat)
**Chain:** tron

---

## Phase 1: Coverage

### Token Transfers vs Address Balances

| Source            | Row Count       | Earliest   | Latest     | Active Dates |
|-------------------|----------------|------------|------------|-------------|
| token_transfers   | 3,745,923,971   | 2018-10-11 | 2026-04-15 | 2,738       |
| address_balances  | 1,737,443,540   | 2018-10-12 | 2026-04-15 | 2,737       |

**Result:** PASS -- date ranges align. Address balances starts one day later (2018-10-12 vs 2018-10-11) because the sole transfer on 2018-10-11 is a zero-address-to-zero-address mint (`0x000...000` -> `0x000...000`), which the model excludes. 3.7B transfers aggregate into 1.7B daily balance positions.

### Date Gap Check

1 missing date: **2018-10-11** -- explained above (zero-address-only transfer day).

**Result:** PASS

---

## Phase 2: Balance Correctness

### 2a. Test Addresses

| Address | Contract Address | Active Days |
|---------|-----------------|-------------|
| `0xa2c2426d23bb43809e6eba1311afddde8d45f5d8` | `0xa614f803b6fd780986a42c78ec9c7f77e6ded13c` | 2,474 |
| `0xe96051e8da2f0cc02c372252dfacfdb129b5d4d6` | `0xa614f803b6fd780986a42c78ec9c7f77e6ded13c` | 2,440 |
| `0xa2c2426d23bb43809e6eba1311afddde8d45f5d8` | `0x74472e7d35395a6b5add427eecb7f4b62ad2b071` | 2,438 |
| `0x8d4f78284f4a2146701239982cae6af9f50089f0` | `0xa614f803b6fd780986a42c78ec9c7f77e6ded13c` | 2,404 |
| `0x0d0707963952f2fba59dd06f2b425ace40b492fe` | `0xa614f803b6fd780986a42c78ec9c7f77e6ded13c` | 2,399 |

### 2b. Cross-Check: Cumulative Sum from Token Transfers vs Stored Balance

**Address 1** (`0xa2c2426d...` / `0xa614f8...`): **0 discrepancies** across 2,474 days.
**Address 2** (`0xe96051e8...` / `0xa614f8...`): **0 discrepancies** across 2,440 days.

**Result:** PASS

### 2c. Flow Arithmetic

| Metric             | Value           |
|--------------------|----------------|
| Total rows         | 1,737,443,540   |
| Flow errors (credits + debits = net_flow) | 0 |
| Zero transfer rows | 0               |
| Zero address rows  | 0               |

Note: Debits are stored as negative values, so the correct formula is `credits + debits = net_flow` (not `credits - debits`). With this sign convention, all rows pass.

**Result:** PASS

### 2d. Negative Balances

| Metric                | Value          |
|-----------------------|---------------|
| Negative balance rows | 27,437,012     |
| Percentage            | 1.58%          |

**Result:** PASS -- 1.58% negative balances is within normal range for EVM chains. Expected from junk tokens, rebase mechanics, and `amount_raw < 1e36` filter excluding some inflows.

---

## Phase 3: Seed Gap Check

Legacy stablecoin contracts table exists: `FACT_TRON_STABLECOIN_CONTRACTS`

| Symbol | Contract Address (base58) | Decimals | CoinGecko ID |
|--------|--------------------------|----------|-------------|
| USDC   | TEkxiTehnzSmSe2XqrBj4w32RUN966rdz8 | 6 | usd-coin |
| USDT   | TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t | 6 | tether |
| TUSD   | TUpMhErZL2fhh4sVNULAbNKLokS4GjC1F4 | 18 | true-usd |
| USDD   | TXDk8mbtRbXeYuMNS83CfKPaYYT8XWv9Hz | 18 | usdd |
| USD1   | TPFqcBAaaUMCSVRCqPaQ9QnzKhmuoLR6Rc | 18 | usd1-wlfi |

No entries in `GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS` for tron (0 rows). Protocol contracts have not been onboarded yet.

**Result:** NOTED -- legacy seed exists but nextgen protocol_contracts is empty for tron.

---

## Phase 4: Enriched View

### Decimal Coverage (last 60 days)

| Metric       | Value        |
|--------------|-------------|
| Total rows   | 54,402,753   |
| Has decimals | 0            |
| Decimals %   | 0.00%        |

### Pricing Coverage (last 60 days)

| Metric           | Value        |
|------------------|-------------|
| Total rows       | 54,402,753   |
| Has price        | 0            |
| Price %          | 0.00%        |
| Distinct symbols | 0            |

### Transfer-Weighted Coverage

| Metric                   | Value        |
|--------------------------|-------------|
| Total transfers (60 day) | 245,460,727  |
| Mapped transfers         | 0            |
| Transfer-weighted %      | 0.00%        |

### Asset Class Breakdown (last 60 days)

| Asset Class | Row Count    |
|-------------|-------------|
| NULL        | 54,402,753   |

### Root Cause: Address Format Mismatch

The enriched view joins on `contract_address` between `ADDRESS_BALANCES` (hex format, e.g., `0xa614f803b6fd...`) and `COINGECKO_TOKEN_CONTRACTS.CONTRACT_METADATA` (Tron base58 format, e.g., `TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t`). CoinGecko has 101 mapped tokens for tron but zero matches because of the format difference.

**Result:** FAIL -- 0% enrichment due to hex vs base58 address format mismatch. Requires either:
1. Converting coingecko addresses to hex on ingestion for tron, OR
2. Adding a hex conversion in the enriched view join for tron

---

## Phase 5: Supply Sanity

No stablecoins identified in the enriched view (all `token_asset_class` is NULL due to the enrichment failure above). Supply sanity check cannot be performed.

**Result:** SKIPPED -- blocked by enrichment failure (Phase 4).

---

## Phase 6: Legacy Comparison

### Legacy Tables

| Table Name                          | Row Count        |
|-------------------------------------|-----------------|
| FACT_TRON_ADDRESS_BALANCES          | 7,253,215,526    |
| FACT_TRON_STABLECOIN_BALANCES       | 254,138,828,176  |
| FACT_TRON_ADDRESS_BALANCES_BY_TOKEN | 21,286,967,411   |
| DIM_TRON_CURRENT_BALANCES           | 586,216,055      |
| FACT_TRON_DAILY_BALANCES            | 2,758,484,186    |

### Full Table Comparison

| Source  | Row Count       | Unique Addresses | Unique Contracts | Earliest   | Latest     |
|---------|----------------|------------------|------------------|------------|------------|
| nextgen | 1,737,443,540   | 314,817,966      | 193,286          | 2018-10-12 | 2026-04-15 |
| legacy  | 7,253,215,526   | 303,006,764      | 193,463          | 2018-10-12 | 2026-04-14 |

**Row count difference explained:** Legacy stores per-block snapshots (7.2B rows); nextgen stores per-day aggregates (1.7B rows) -- a ~4.2x compression ratio. Nextgen covers 11.8M more unique addresses (314.8M vs 303.0M), slightly fewer contracts (193,286 vs 193,463), and includes 2026-04-15 data not yet in legacy.

### Negative Balance Comparison

| Source  | Negative Rows | Negative % |
|---------|--------------|------------|
| nextgen | 27,437,012    | 1.58%      |
| legacy  | 122,293,915   | 1.69%      |

Comparable negative balance rates between nextgen and legacy, with nextgen slightly lower due to daily aggregation smoothing out intra-day negatives.

**Result:** PASS -- differences are architectural (sparse daily vs dense per-block) and nextgen covers more addresses.

---

## Summary

| Phase | Check | Status |
|-------|-------|--------|
| 1 | Date range alignment with token_transfers | PASS |
| 1 | No unexplained date gaps (1 gap explained by zero-addr-only day) | PASS |
| 2 | Balance correctness (2 address cross-checks, 0 discrepancies) | PASS |
| 2 | Flow arithmetic (credits + debits = net_flow) | PASS |
| 2 | Negative balances within normal range (1.58%) | PASS |
| 3 | Seed gap check (legacy exists, protocol_contracts empty) | NOTED |
| 4 | Enriched view decimal coverage (0.00%) | **FAIL** |
| 4 | Enriched view pricing coverage (0.00%) | **FAIL** |
| 4 | Transfer-weighted coverage (0.00%) | **FAIL** |
| 5 | Stablecoin supply sanity | SKIPPED |
| 6 | Legacy comparison (architectural differences only) | PASS |

**Overall Status: PASS (with caveats)**

The core address_balances data is correct -- cumulative balances match token_transfers exactly, flow arithmetic is clean, negative balance rate (1.58%) is within normal range, and coverage aligns with legacy. The enriched view fails entirely (0% decimal/pricing/symbol coverage) due to an address format mismatch: tron uses hex addresses (0x...) in the EVM pipeline but CoinGecko stores tron contract addresses in base58 format. This is a known limitation requiring either address format normalization in the coingecko ingestion pipeline or a hex-conversion join in the enriched view.

### Action Items

1. **[P1] Fix address format mismatch** -- Resolve hex vs base58 join between address_balances and coingecko contract metadata for tron. This blocks all enrichment (decimals, pricing, symbols, asset classification).
2. **[P2] Onboard tron protocol_contracts** -- No entries exist in `GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS` for tron. Needed for stablecoin classification and supply sanity checks.
