# Address Balances Validation: abstract

**Date:** 2026-04-16
**Validator:** Claude Code
**Status:** PASS

## Phase 1: Coverage

| Metric | Value |
|--------|-------|
| Balance rows | 42,131,030 |
| Unique addresses | 4,193,514 |
| Unique contracts | 48,012 |
| Active dates | 532 |
| Token_transfers dates | 532 |
| **Date gaps** | **0** |
| Earliest | 2024-10-30 |
| Latest | 2026-04-15 |
| Upstream transfers | 686,400,880 |

**Result:** PASS.

## Phase 2: Balance Correctness

| Check | Value |
|-------|-------|
| Flow arithmetic errors | 0 |
| Zero-address rows | 0 |
| Zero-transfer rows | 0 |
| Negative balance rows | 328,310 |
| Negative balance % | **0.779%** |

Lowest negative balance % of the whole small-medium tier (cleaner than ink 3.93%, soneium 2.85%, unichain 8.30%).

### Cross-Check vs Token Transfers

Highest-activity non-system address:

| Address | Contract | Rows Compared | Mismatches |
|---------|----------|--------------:|-----------:|
| `0xe089d0c10d8d576430c97bda83acdcb142beb3e8` | `0x84a71ccd554cc1b02749b35d22f684cc8ec987e1` | 464 | **0** |

**Result:** PASS.

## Phase 4: Enriched View (last 60 days)

| Metric | Value |
|--------|-------|
| Total rows | 2,943,178 |
| Decimals coverage | **16.0%** |
| Pricing coverage | **15.9%** |
| Distinct symbols | 63 |
| Stablecoin rows | 0 |

**WARNING:** Decimals/pricing coverage is the lowest in the rollout so far (batch 1 ranged 37.6%–77.6%). Row-count coverage is dragged down by a long tail of junk/spam tokens on Abstract. Transfer-weighted coverage (not measured here) is likely materially higher — see Artemis-xyz/dbt#3746.

### Current Balances Uniqueness

| Metric | Value |
|--------|-------|
| Total positions | 10,013,173 |
| Distinct positions | 10,013,173 |
| Uniqueness | **PASS** |

## Phase 6: Legacy Comparison

No legacy `FACT_ABSTRACT_ADDRESS_BALANCES*` table exists — skipped.

## Seed Gaps

**Abstract has zero entries in `PROTOCOL_CONTRACTS`.** Same pattern as batch 1 small chains.

| Metric | Value |
|--------|-------|
| Protocol_contracts rows | 0 |
| Stablecoins configured | 0 |

**Action:** Abstract has material USDC/USDT deployments that need seed entries before stablecoin supply aggregation (Phase 5) becomes meaningful.

## Overall

| Check | Status |
|-------|--------|
| Coverage | PASS |
| Date gaps | PASS (0) |
| Flow arithmetic | PASS |
| Zero-addr rows | PASS |
| Neg balance < 10% | PASS (0.78%) |
| Cross-check | PASS (0 diff) |
| Uniqueness | PASS |
| Enrichment coverage | WARN (16% decimals — junk-token tail) |

Abstract is production-ready for address_balances. Seed gap + enrichment coverage filed as follow-ups.
