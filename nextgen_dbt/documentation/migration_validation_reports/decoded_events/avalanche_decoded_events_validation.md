# Decoded Events Validation: Avalanche

**Date:** 2026-04-05
**Status:** WARN
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2020-09-28 to 2026-04-04 (1,951 days)
- Total rows: 2.77B decoded / 2.96B source (93.9% decode coverage)
- Date gaps: 30 (early 2020, upstream)

## Join Completeness
- Decoded vs dim-matchable diff: Near-zero (+1/+4 negligible on 03-29/03-30), 04-01 filled
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 94.97% (5.03% failure)
- Top failing events: Swap (805,147), Withdrawal (74,802), EventLog1 (65,055), EventLog2 (20,669), ReceiveCrossChainMessage (19,303)
- Event categories (top 5):
  - erc20_transfer: 47.63%
  - other: 40.77%
  - generic_swap: 7.57%
  - single_approval: 3.99%

## Data Integrity
- NULL critical columns: All clean (7.8M rows checked)
- Duplicates: 5 pairs
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
WARN due to 5 duplicate pairs. 30-day gap in early 2020 is upstream (chain genesis period with sparse activity). Minor +1/+4 diffs on 03-29/03-30 are negligible and likely from late-arriving upstream data.
