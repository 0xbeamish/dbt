# Address Balances Validation: worldchain

**Date:** 2026-04-16
**Validator:** Claude Code
**Status:** PASS

## Phase 1: Coverage

| Metric | Value |
|--------|-------|
| Balance rows | 804,097,514 |
| Unique addresses | 196,558,270 |
| Unique contracts | 241,217 |
| Active dates | 615 |
| Token_transfers dates | 615 |
| **Date gaps** | **0** |
| Upstream transfers | 2,197,971,590 |

## Phase 2: Balance Correctness

| Check | Value |
|-------|-------|
| Flow arithmetic errors | 0 |
| Zero-address rows | 0 |
| Zero-transfer rows | 0 |
| Negative balance rows | 1,637,031 |
| Negative balance % | **0.204%** |

### Cross-Check vs Token Transfers

| Address | Contract | Rows Compared | Mismatches |
|---------|----------|--------------:|-----------:|
| `0x610e319b...d37c233774ba39` | `0x79a02482...34db4cd24d1` | 595 | **0** |

## Phase 4: Enriched View (last 60 days)

| Metric | Value |
|--------|-------|
| Total rows | 67,775,580 |
| Decimals coverage | **28.0%** |
| Pricing coverage | **27.5%** |
| Distinct symbols | 27 |
| Stablecoin rows | 0 |

### Current Balances Uniqueness

| Metric | Value |
|--------|-------|
| Total positions | 247,471,919 |
| Distinct positions | 247,471,919 |
| Uniqueness | **PASS** |

## Phase 6: Legacy Comparison

No legacy `FACT_WORLDCHAIN_ADDRESS_BALANCES*` table exists — skipped.

## Seed Gap

**Worldchain has zero entries in `PROTOCOL_CONTRACTS`.**

| Metric | Value |
|--------|-------|
| Protocol_contracts rows | 0 |
| Stablecoins configured | 0 |

**Action:** USDC.e, WLD, and WETH need seed entries. World ID-native stablecoin and token activity is non-trivial — supply aggregation (Phase 5) is not executable until seeds land.

## Overall

| Check | Status |
|-------|--------|
| Coverage | PASS |
| Date gaps | PASS (0) |
| Flow arithmetic | PASS |
| Zero-addr rows | PASS |
| Neg balance < 10% | PASS (0.20%) |
| Cross-check | PASS (0 diff) |
| Uniqueness | PASS |
| Enrichment coverage | 28.0% (normal for junk-tail chain) |

Worldchain is production-ready for address_balances. Seed gaps filed as follow-up.
