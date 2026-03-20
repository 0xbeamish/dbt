# Decoded Events Validation: Unichain

**Date:** 2026-03-18
**Status:** PASS

## Coverage
- Date range: 2024-11-05 to 2026-03-17 (495 days)
- Total rows: 376,977,941 decoded / 424,512,025 source (88.8% decode coverage)
- Date gaps: 3 dates (2024-11-09, 2024-12-25, 2024-12-26) — confirmed missing in source too, not a pipeline issue

## Join Completeness
- Decoded vs dim-matchable diff: **0 on all 7 dates checked**
- Missing decoded events: **0**
- Orphan rows: **0**

## Decode Quality
- Success rate: **97.19%** (47,482 failures in 3-day window)
- Top failing events:
  - `LiquidityBurnt` (22,991) — Uniswap V3/V4 complex ABI
  - `LiquidityMinted` (22,976) — Uniswap V3/V4 complex ABI
  - `Rebalance` (1,212)
  - `CommitReportAccepted` (187)

## Event Category Breakdown (3-day)
| Category | Type | Count | % |
|----------|------|-------|---|
| token_transfer | erc20_transfer | 791,013 | 46.8% |
| swap | generic_swap | 444,857 | 26.3% |
| other | other | 412,926 | 24.4% |
| approval | single_approval | 42,963 | 2.5% |

## Data Integrity
- NULL critical columns: **All clean** (0 NULLs across 8 columns)
- Duplicates: **0**
- Hash chain integrity: **Verified** (0 mismatches)

## Metadata
- Recency watermark: 2026-03-18 05:15:15.832
- Last synced: 2026-03-18 11:28:22.861
