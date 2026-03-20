# Decoded Events Validation: OPTIMISM

**Date:** 2026-03-19
**Status:** PASS

## Coverage
- Date range: 2021-11-11 to 2026-03-19 (1,590 days)
- Total rows: 6,871,045,991 decoded / 6,967,673,680 source (98.6% decode coverage)
- Date gaps: None

## Join Completeness
- Decoded vs dim-matchable diff: 0 on all 8 recent dates
- Missing decoded events: 0
- Orphan rows: 0

## Decode Quality
- Success rate: 99.91% (52,328 failures in 3-day window)
- Event category breakdown (3-day):
  - other/other: 54.23%
  - token_transfer/erc20_transfer: 30.47%
  - approval/single_approval: 13.47%
  - swap/generic_swap: 1.83%

## Data Integrity
- NULL critical columns: All clean (60,819,606 rows checked)
- Duplicates: 0
- Hash chain integrity: Verified (0 mismatches)

## Metadata
- Recency watermark: 2026-03-19 07:15:49.048
- Last synced: 2026-03-19 16:27:20.507
