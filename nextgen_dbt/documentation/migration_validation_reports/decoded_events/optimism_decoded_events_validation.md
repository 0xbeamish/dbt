# Decoded Events Validation: Optimism

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2021-11-11 to 2026-04-05 (1,607 days)
- Total rows: 7.17B decoded / 7.28B source (98.4% decode coverage)
- Date gaps: None

## Join Completeness
- Decoded vs dim-matchable diff: All zeros; 04-01 filled (17.8M backfilled)
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 99.27% (0.73% failure)
- Top failing events: Swap (1,043,234), Add (85,151), Withdrawal (79,404)
- Event categories (top 5):
  - other: 65.84%
  - erc20_transfer: 20.47%
  - single_approval: 12.64%
  - generic_swap: 1.05%
  - eip223_transfer: 0.00%

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
Excellent coverage and decode quality. 98.4% decode coverage and 99.27% success rate reflect mature dim topic coverage for the Optimism ecosystem.
