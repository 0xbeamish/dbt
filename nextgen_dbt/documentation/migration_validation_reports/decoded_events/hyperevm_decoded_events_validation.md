# Decoded Events Validation: HyperEVM

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2025-02-18 to 2026-04-05 (412 days)
- Total rows: 447M decoded / 494M source (90.6% decode coverage)
- Date gaps: None

## Join Completeness
- Decoded vs dim-matchable diff: All zeros; 04-01 filled (923K backfilled)
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 85.54% (14.46% failure)
- Top failing events: Swap (813,422), Withdrawal (35,683), RewardAdded (5,049)
- Event categories (top 5):
  - erc20_transfer: 46.12%
  - other: 32.34%
  - generic_swap: 14.72%
  - single_approval: 6.80%
  - all_approval: 0.02%

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
14.5% decode failure rate is driven by Swap UDF decode issues. This is a known limitation of the current decode UDF with certain DEX swap signatures on HyperEVM.
