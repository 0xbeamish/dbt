# Decoded Events Validation: Sei

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2024-05-27 to 2026-04-05 (679 days)
- Total rows: 937M decoded / 1.70B source (55.2% decode coverage)
- Date gaps: None

## Join Completeness
- Decoded vs dim-matchable diff: All zeros across daily diff; 04-01 filled
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 97.55% (2.45% failure)
- Top failing events: Swap (104K), Withdrawal (9.5K), Transfer/EIP-223 (4.6K)
- Event categories (top 5):
  - other: 71.3%
  - erc20_transfer: 19.4%
  - generic_swap: 7.7%
  - single_approval: 1.6%

## Data Integrity
- NULL critical columns: All clean (1.95M NULL-safe checked)
- Duplicates: 0
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: synced_through_ts = 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
Low 55% decode coverage driven by limited dim topic coverage for Sei. Many Sei-native event signatures are not yet classified in the events metadata dimension, resulting in unmatched rows that bypass decoding. This is a dim coverage gap, not a pipeline issue.
