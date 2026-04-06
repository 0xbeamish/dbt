# Decoded Events Validation: Tempo

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2026-01-16 to 2026-04-05 (79 days)
- Total rows: 4.74M decoded / 5.09M source (93.0% decode coverage)
- Date gaps: 1 (2026-01-18 — upstream gap)

## Join Completeness
- Decoded vs dim-matchable diff: All zeros across daily diff; 04-01 filled
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 99.72% (0.28% failure)
- Top failing events: ApprovalForAll (2.7K), CommitReportAccepted (723), RedeemedDelegation (108)
- Event categories (top 5):
  - erc20_transfer: 67.2%
  - other: 18.2%
  - single_approval: 11.2%
  - generic_swap: 3.1%
  - all_approval: 0.24%

## Data Integrity
- NULL critical columns: All clean (834K NULL-safe checked)
- Duplicates: 0
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: synced_through_ts = 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
Newest chain in the validation set at only 79 days of history. High decode success rate (99.72%) and strong coverage (93.0%). Small total volume makes this a low-risk chain.
