# Decoded Events Validation: BASE

**Date:** 2026-03-20
**Status:** PASS

## Coverage
- Date range: 2023-06-15 to 2026-03-18 (993 days)
- Total rows: 21,494,261,113 decoded / 22,419,545,114 source (95.9% decode coverage)
- Date gaps: 15 early days (Jun-Jul 2023, pre-mainnet) — upstream gap, fact_events has <34 rows/day on those dates

## Join Completeness
- Decoded vs dim-matchable diff: 0 on all 7 recent dates
- Missing decoded events: 0
- Orphan rows: 0

## Decode Quality
- Success rate: 99.90% (142,897 failures in 3-day window)
- Event category breakdown (3-day):
  - other/other: 52.57%
  - token_transfer/erc20_transfer: 35.01%
  - approval/single_approval: 8.04%
  - swap/generic_swap: 4.35%

## Data Integrity
- NULL critical columns: All clean (143,468,807 rows checked)
- Duplicates: 0
- Hash chain integrity: Verified (0 mismatches)

## Metadata
- Recency watermark: 2026-03-19 07:15:49.048
- Last synced: 2026-03-19 20:43:40.162
