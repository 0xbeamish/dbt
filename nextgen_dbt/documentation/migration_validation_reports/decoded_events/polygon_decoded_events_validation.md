# Decoded Events Validation: POLYGON

**Date:** 2026-03-20
**Status:** PASS

## Coverage
- Date range: 2020-05-30 to 2026-03-19 (2,102 days)
- Total rows: 40,083,412,517 decoded / 41,506,353,872 source (96.6% decode coverage)
- Date gaps: 18 early days (May-Jun 2020, pre-mainnet sparse data) — upstream gap

## Join Completeness
- Decoded vs dim-matchable diff: 0 on Mar 13-18 (complete days)
- Mar 19: partial day (-135M diff) — staging created mid-day, next incremental will catch up
- Missing decoded events: 0 (excluding Mar 19 partial)
- Orphan rows: 0

## Decode Quality
- Success rate: 99.99% (42,736 failures in 3-day window)
- Event category breakdown (Mar 17-19, complete days):
  - other/other: 63.83%
  - token_transfer/erc20_transfer: 21.76%
  - approval/single_approval: 13.48%
  - swap/generic_swap: 0.80%
  - approval/all_approval: 0.13%

## Data Integrity
- NULL critical columns: All clean (321,257,653 rows checked)
- Duplicates: 0
- Hash chain integrity: Verified (0 mismatches on Mar 18)

## Metadata
- Recency watermark: 2026-03-19 07:15:49.048
- Last synced: 2026-03-20 02:00:35.968
