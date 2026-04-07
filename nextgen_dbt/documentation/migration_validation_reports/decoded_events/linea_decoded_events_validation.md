# Decoded Events Validation: Linea

**Date:** 2026-04-06
**Status:** PASS
**Context:** Full-history dedup audit (#3623)

## Coverage
- Date range: 2023-07-06 to 2026-04-05 (1,001 days)
- Total rows: 711M decoded / 790M source (89.9% decode coverage)
- Date gaps: 4 (2023-07-07 to 2023-07-10, upstream)

## Join Completeness
- Decoded vs dim-matchable diff: All zeros; 04-01 filled (96K backfilled)
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 91.83% (8.17% failure)
- Top failing events: Swap (41,074), Withdrawal (8,778), CommitReportAccepted (2,694)
- Event categories (top 5):
  - other: 46.30%
  - erc20_transfer: 38.60%
  - generic_swap: 9.55%
  - single_approval: 5.49%
  - all_approval: 0.06%

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 2 pairs (2 excess rows) on 2026-02-02 — negligible on 711M rows
- Hash chain integrity: Verified

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
4 date gaps at chain genesis (2023-07-07 through 2023-07-10) are upstream data gaps with no dim-matchable events on those dates.
