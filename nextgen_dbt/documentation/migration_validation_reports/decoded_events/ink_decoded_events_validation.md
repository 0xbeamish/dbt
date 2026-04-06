# Decoded Events Validation: Ink

**Date:** 2026-04-05
**Status:** WARN
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2024-12-07 to 2026-04-04 (484 days)
- Total rows: 170M decoded / 267M source (63.6% decode coverage)
- Date gaps: None

## Join Completeness
- Decoded vs dim-matchable diff: Near-zero (+1/+2 on 03-29/03-30); 04-01 filled (525K backfilled)
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 96.31% (3.69% failure)
- Top failing events: Swap (87,961), Withdrawal (13,102), NftSettingsSet (2,018)
- Event categories (top 5):
  - other: 61.80%
  - erc20_transfer: 25.00%
  - single_approval: 9.56%
  - generic_swap: 3.63%
  - all_approval: 0.01%

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 3 pairs (boundary artifacts)
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
WARN status due to 3 duplicate pairs, which are boundary artifacts from the backfill window edges. Low 63.6% decode coverage is expected given limited dim topic coverage for Ink's ecosystem-specific event signatures.
