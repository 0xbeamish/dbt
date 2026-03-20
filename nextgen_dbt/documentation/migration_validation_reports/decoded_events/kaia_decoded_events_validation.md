# Decoded Events Validation: KAIA

**Date:** 2026-03-19
**Status:** PASS

## Coverage
- Date range: 2019-06-28 to 2026-03-19 (2,456 days with dim-matchable events)
- Total rows: 2,236,758,469 decoded / 3,995,603,913 source (56.0% decode coverage)
- Dim-matchable dates: 2,456 / 2,458 fact_events dates (2 days with no dim-matchable events)
- Date gaps: 1 (2019-06-29 — within fact_events gap, not a pipeline issue)

## Join Completeness
- Decoded vs dim-matchable diff: 0 on all 8 recent dates
- Missing decoded events: 0
- Orphan rows: 0

## Decode Quality
- Success rate: 99.89% (914 failures in 3-day window)
- Event category breakdown (3-day):
  - token_transfer/erc20_transfer: 47.61%
  - other/other: 35.26%
  - approval/single_approval: 11.89%
  - swap/generic_swap: 5.13%
  - approval/all_approval: 0.11%

## Data Integrity
- NULL critical columns: All clean (798,000 rows checked)
- Duplicates: 0
- Hash chain integrity: Verified (0 mismatches)

## Metadata
- Recency watermark: 2026-03-19 07:15:49.048
- Last synced: 2026-03-19 08:48:40.496
