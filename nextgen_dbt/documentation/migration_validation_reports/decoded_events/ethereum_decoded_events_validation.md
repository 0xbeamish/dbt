# Decoded Events Validation: ETHEREUM

**Date:** 2026-03-19
**Status:** PASS

## Coverage
- Date range: 2015-08-08 to 2026-03-19 (3,877 days)
- Total rows: 6,256,218,207 decoded / 6,447,696,379 source (97.0% decode coverage)
- Date gaps: None

## Join Completeness
- Decoded vs dim-matchable diff: 0 on all 8 recent dates
- Missing decoded events: 0
- Orphan rows: 0

## Decode Quality
- Success rate: 99.78% (34,214 failures in 3-day window)
- Event category breakdown (3-day):
  - token_transfer/erc20_transfer: 64.20%
  - other/other: 23.60%
  - swap/generic_swap: 6.93%
  - approval/single_approval: 5.14%
  - approval/all_approval: 0.08%
  - token_transfer/nonstandard_burn: 0.04%
  - token_transfer/nonstandard_mint: <0.01%

## Data Integrity
- NULL critical columns: All clean (15,871,334 rows checked)
- Duplicates: 0
- Hash chain integrity: Verified (0 mismatches)

## Metadata
- Recency watermark: 2026-03-19 07:15:49.048
- Last synced: 2026-03-19 15:24:32.882
