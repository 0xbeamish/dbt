# Decoded Events Validation: Base

**Date:** 2026-04-06
**Status:** FAIL
**Context:** Full-history dedup audit (#3623)

## Coverage
- Date range: 2023-06-15 to 2026-04-04 (1,010 days)
- Total rows: 22.3B decoded / 23.3B source (95.6% decode coverage)
- Date gaps: 15 (Jun-Jul 2023, upstream)

## Join Completeness
- Decoded vs dim-matchable diff: All zeros, 04-01 filled (54M rows)
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 98.21% (1.79% failure)
- Top failing events: Swap (5,093,260), Withdrawal (1,420,056), TransferSingle (681,495), Transfer/EIP-223 (268,279)
- Event categories (top 5):
  - other: 61.24%
  - erc20_transfer: 26.95%
  - single_approval: 9.15%
  - generic_swap: 2.65%

## Data Integrity
- NULL critical columns: All clean
- **Duplicates: 247 pairs (247 excess rows) across 69 dates (2023-08-18 to 2026-03-18)**
- Hash chain integrity: Verified

## Pipeline Health
- Recency watermark: 2026-04-04
- Health: OK (2 days stale)

## Triage

| Field | Value |
|-------|-------|
| **Severity** | MEDIUM |
| **Root Cause** | Self-reinforcing dupe fan-out via existing_decoded LEFT JOIN |
| **Impact** | 247 excess rows across 69 dates. Negligible on 22.3B rows but should be cleaned for consistency |
| **Fix Type** | Operational (Snowflake dedup) |
| **Fix Command** | CTAS dedup → DELETE → INSERT on NEXTGEN_EVM_3XL |
| **Downstream Impact** | Re-validate token_transfers after dedup |
| **Verification** | Re-run Phase 4.2 full-history dupe check, expect 0 |

## Notes
Largest chain by decoded row count (22.3B). Previous audit reported 0 dupes; full-history scan found 247 pairs. 15-day gap in Jun-Jul 2023 is upstream.
