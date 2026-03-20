# Decoded Events Validation: AVALANCHE

**Date:** 2026-03-19
**Status:** PASS

## Coverage
- Date range: 2020-09-28 to 2026-03-18 (1,934 days with dim-matchable events)
- Total rows: 2,722,337,829 decoded / 2,888,021,284 source (94.3% decode coverage)
- Dim-matchable dates: 1,934 / 1,964 fact_events dates (30 days with no dim-matchable events)
- Date gaps: None (within decoded range)

## Join Completeness
- Decoded vs dim-matchable diff: 0 on all 7 recent dates
- Missing decoded events: 0
- Orphan rows: 0

## Decode Quality
- Success rate: 99.08% (102,040 failures in 3-day window)
- Event category breakdown (3-day):
  - token_transfer/erc20_transfer: 48.39%
  - other/other: 33.08%
  - approval/single_approval: 10.19%
  - swap/generic_swap: 8.30%
  - token_transfer/nonstandard_burn: 0.02%

## Data Integrity
- NULL critical columns: All clean (11,131,965 rows checked)
- Duplicates: 0
- Hash chain integrity: Verified (0 mismatches)

## Metadata
- Recency watermark: 2026-03-19 07:15:49.048
- Last synced: 2026-03-19 08:48:40.496
