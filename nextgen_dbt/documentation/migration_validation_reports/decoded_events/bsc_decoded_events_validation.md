# Decoded Events Validation: BSC

**Date:** 2026-03-20
**Status:** PASS

## Coverage
- Date range: 2020-08-29 to 2026-03-20 (2,030 days)
- Total rows: 43,258,020,006 decoded / 45,562,500,965 source (95.0% decode coverage)
- Date gaps: None

## Join Completeness
- Decoded vs dim-matchable diff: 0 on all 8 recent dates
- Missing decoded events: 0
- Orphan rows: 0

## Decode Quality
- Success rate: 99.96% (63,794 failures in 3-day window)
- Event category breakdown (3-day):
  - token_transfer/erc20_transfer: 53.39%
  - other/other: 20.87%
  - approval/single_approval: 13.73%
  - swap/generic_swap: 11.96%
  - token_transfer/nonstandard_burn: 0.05%

## Data Integrity
- NULL critical columns: All clean (167,960,575 rows checked)
- Duplicates: 0
- Hash chain integrity: Verified (0 mismatches)

## Metadata
- Recency watermark: 2026-03-19 07:15:49.048
- Last synced: 2026-03-20 10:02:20.732
