# Decoded Events Validation: Kaia

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2019-06-28 to 2026-04-05 (2,473 days)
- Total rows: 2.24B decoded / 4.01B source (55.9% decode coverage)
- Date gaps: 1 (2019-06-29, no dim-matchable events upstream)

## Join Completeness
- Decoded vs dim-matchable diff: All zeros; 04-01 filled (264K backfilled)
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 97.30% (2.70% failure)
- Top failing events: Withdrawal (24,615), Swap (14,656), AssertionCreated (2,040)
- Event categories (top 5):
  - erc20_transfer: 42.33%
  - other: 41.91%
  - single_approval: 10.33%
  - generic_swap: 5.32%
  - all_approval: 0.11%

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
Low 55.9% decode coverage reflects limited dim topic coverage for Kaia's event signatures. Single date gap on 2019-06-29 is an upstream data issue (no dim-matchable events on that date).
