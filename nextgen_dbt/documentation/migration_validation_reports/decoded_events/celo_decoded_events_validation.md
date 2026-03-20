# Decoded Events Validation: CELO

**Date:** 2026-03-19
**Status:** PASS

## Coverage
- Date range: 2020-04-22 to 2026-03-18 (2,157 days)
- Total rows: 4,688,944,640 decoded / 5,834,029,384 source (80.4% decode coverage)
- Date gaps: None

## Join Completeness
- Decoded vs dim-matchable diff: 0 on all 7 recent dates
- Missing decoded events: 0
- Orphan rows: 0

## Decode Quality
- Success rate: 99.97% (5,038 failures in 3-day window)
- Event category breakdown (3-day):
  - token_transfer/erc20_transfer: 89.41%
  - approval/single_approval: 5.60%
  - other/other: 3.37%
  - swap/generic_swap: 1.62%
  - token_transfer/nonstandard_burn: <0.01%

## Data Integrity
- NULL critical columns: All clean (19,324,492 rows checked)
- Duplicates: 0
- Hash chain integrity: Verified (0 mismatches)

## Metadata
- Recency watermark: 2026-03-19 07:15:49.048
- Last synced: 2026-03-19 14:01:58.186
