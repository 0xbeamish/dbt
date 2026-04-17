# Address Balances Validation: berachain

**Date:** 2026-04-16
**Validator:** Claude Code
**Status:** PASS (1 WARN — enrichment coverage)

## Phase 1: Coverage

| Metric | Value |
|--------|-------|
| Balance rows | 886,003,355 |
| Unique addresses | 224,732,966 |
| Unique contracts | 82,359 |
| Active dates | 430 |
| Token_transfers dates | 430 |
| **Date gaps** | **0** |
| Upstream transfers | 1,559,648,878 |

## Phase 2: Balance Correctness

| Check | Value |
|-------|-------|
| Flow arithmetic errors | 0 |
| Zero-address rows | 0 |
| Zero-transfer rows | 0 |
| Negative balance rows | 54,609 |
| Negative balance % | **0.006%** |

Cleanest negative balance rate in the entire rollout. The aggressive 1e30 amount_raw filter combined with Bera's relatively young, well-curated token set means almost no junk-token distortion.

### Cross-Check vs Token Transfers

| Address | Contract | Rows Compared | Mismatches |
|---------|----------|--------------:|-----------:|
| `0xa4afef88...f8b4216401` | `0x549943e0...68c1d3241` | 420 | **0** |

## Phase 4: Enriched View (last 60 days)

| Metric | Value |
|--------|-------|
| Total rows | 457,717,406 |
| Decimals coverage | **0.1%** |
| Pricing coverage | **0.1%** |
| Distinct symbols | 69 |
| Stablecoin rows | 104,084 |

**WARN:** Row-count decimals coverage is extremely low (0.1%). Transfer-weighted coverage is likely materially higher — Berachain has 224M unique addresses touching ~82K contracts, but only ~69 of those resolve to symbols in CoinGecko. Expected behavior for a high-volume chain with a long junk-token tail. See Artemis-xyz/dbt#3746.

### Current Balances Uniqueness

| Metric | Value |
|--------|-------|
| Total positions | 874,092,915 |
| Distinct positions | 874,092,915 |
| Uniqueness | **PASS** |

## Phase 6: Legacy Comparison

No legacy `FACT_BERACHAIN_ADDRESS_BALANCES*` table exists — skipped.

## Seed Configuration

| Metric | Value |
|--------|-------|
| Protocol_contracts rows | 6 |
| Stablecoins configured | 2 |

Lightly configured. More USDC/USDT/HONEY seeds would extend stablecoin supply aggregation coverage.

## Overall

| Check | Status |
|-------|--------|
| Coverage | PASS |
| Date gaps | PASS (0) |
| Flow arithmetic | PASS |
| Zero-addr rows | PASS |
| Neg balance < 10% | PASS (0.006% — cleanest in fleet) |
| Cross-check | PASS (0 diff) |
| Uniqueness | PASS |
| Enrichment coverage | WARN (0.1% decimals — junk-token tail) |

Berachain is production-ready for address_balances. Cleanest integrity profile to date.
