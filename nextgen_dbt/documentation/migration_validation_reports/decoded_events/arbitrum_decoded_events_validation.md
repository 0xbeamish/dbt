# Decoded Events Validation: ARBITRUM

**Date:** 2026-03-20
**Status:** PASS (with decode failure note)

## ⚠ NOTE: Higher Decode Failure Rate

Arbitrum has a 6% decode failure rate (vs <1% on most chains). The top failing events are
GMX-related (EventLog1: 1.26M failures, EventLog2: 361K). These are likely complex/non-standard
ABI structures that the decode UDF v5.0 cannot parse. This is a UDF coverage issue, not a
pipeline issue. Flag for UDF improvement.

## Coverage
- Date range: 2021-05-29 to 2026-03-18 (1,755 days)
- Total rows: 6,600,826,185 decoded / 6,990,119,196 source (94.4% decode coverage)
- Date gaps: None

## Join Completeness
- Decoded vs dim-matchable diff: 0 on all 7 recent dates
- Missing decoded events: 0
- Orphan rows: 0

## Decode Quality
- Success rate: 94.00% (895,145 failures in 3-day window)
- Top failing events (7-day):
  - EventLog1: 1,264,168 failures
  - EventLog2: 361,135 failures
  - ParameterUpdated: 78,573 failures
  - EventLog: 49,663 failures
  - RedeemedDelegation: 27,161 failures
- Event category breakdown (3-day):
  - token_transfer/erc20_transfer: 53.46%
  - other/other: 28.96%
  - swap/generic_swap: 9.89%
  - approval/single_approval: 7.68%

## Data Integrity
- NULL critical columns: All clean (14,926,694 rows checked)
- Duplicates: 0
- Hash chain integrity: Verified (0 mismatches)

## Metadata
- Recency watermark: 2026-03-19 07:15:49.048
- Last synced: 2026-03-19 19:17:20.403
