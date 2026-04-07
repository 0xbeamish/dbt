# Decoded Events Validation: Plasma

**Date:** 2026-04-06
**Status:** PASS
**Context:** Full-history dedup audit (#3623)

## Coverage
- Date range: 2025-09-04 to 2026-04-05 (213 days)
- Total rows: 1.006B decoded / 1.019B source (98.7% decode coverage)
- Date gaps: 1 (2025-09-07, upstream)

## Join Completeness
- Decoded vs dim-matchable diff: All zeros; 04-01 filled (490K backfilled)
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 99.91% (0.09% failure)
- Top failing events: Swap (191,737), Withdrawal (6,115), CommitReportAccepted (4,724)
- Event categories (top 5):
  - erc20_transfer: 99.34%
  - other: 0.37%
  - generic_swap: 0.19%
  - single_approval: 0.11%

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 2 pairs (2 excess rows) on 2026-02-02 — negligible on 1.006B rows
- Hash chain integrity: Verified

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
Previous hash mismatches (2,363) are now fully resolved after backfill. 99.34% of decoded events are erc20_transfer, reflecting Plasma's transfer-dominated activity. Near-perfect 99.91% decode success rate.
