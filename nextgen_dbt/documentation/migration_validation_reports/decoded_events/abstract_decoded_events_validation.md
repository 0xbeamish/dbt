# Decoded Events Validation: Abstract

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2024-10-25 to 2026-04-04 (523 days)
- Total rows: 998M decoded / 1.21B source (82.4% decode coverage)
- Date gaps: 4 (2024-10-26 to 2024-10-29, upstream)

## Join Completeness
- Decoded vs dim-matchable diff: All zeros, 04-01 filled
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 99.30% (0.70% failure)
- Top failing events: Swap (57,827), Withdrawal (49,597), ApprovalForAll (3,575)
- Event categories (top 5):
  - erc20_transfer: 87.54%
  - other: 10.83%
  - generic_swap: 1.06%
  - single_approval: 0.57%

## Data Integrity
- NULL critical columns: All clean (8.6M rows checked)
- Duplicates: 0
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
4-day gap at chain genesis (2024-10-26 to 2024-10-29) is upstream -- no events emitted during that window.
