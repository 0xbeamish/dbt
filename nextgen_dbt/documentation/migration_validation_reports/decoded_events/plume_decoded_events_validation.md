# Decoded Events Validation: Plume

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2025-02-20 to 2026-04-05 (400 days)
- Total rows: 145M decoded / 212M source (68.3% decode coverage)
- Date gaps: 10 (early 2025, upstream)

## Join Completeness
- Decoded vs dim-matchable diff: All zeros; 04-01 filled (73K backfilled)
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 93.15% (6.85% failure)
- Top failing events: Swap (47,973), CommitReportAccepted (1,964), Withdrawn (388)
- Event categories (top 5):
  - other: 45.14%
  - erc20_transfer: 41.62%
  - single_approval: 6.76%
  - generic_swap: 6.47%

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
10 date gaps in early 2025 are all upstream data gaps. 68.3% decode coverage reflects limited dim topic coverage for Plume's ecosystem-specific event signatures.
