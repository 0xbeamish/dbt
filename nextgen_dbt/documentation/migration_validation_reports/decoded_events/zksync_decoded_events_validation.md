# Decoded Events Validation: zkSync

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2023-02-14 to 2026-04-05 (1,147 days)
- Total rows: 2.882B decoded / 3.070B source (93.9% decode coverage)
- Date gaps: None

## Join Completeness
- Decoded vs dim-matchable diff: All zeros across daily diff; 04-01 filled
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 99.00% (1.00% failure)
- Top failing events: Swap (5.7K), ApprovalForAll (100), Swap/alt (83)
- Event categories (top 5):
  - erc20_transfer: 74.8%
  - other: 16.6%
  - generic_swap: 4.5%
  - single_approval: 4.1%
  - all_approval: 0.01%

## Data Integrity
- NULL critical columns: All clean (329K NULL-safe checked)
- Duplicates: 0
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: synced_through_ts = 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
Clean validation across the board. Zero date gaps over 1,147 days of history, 93.9% decode coverage, and 99.0% success rate. One of the strongest performing chains in the validation set.
